---
id: rootless-mode
title: Rootless mode
summary: "Rootless mode runs the Docker daemon and every container as an ordinary user, inside a user namespace that RootlessKit creates. Set it up for a new user with Docker's own scripts, follow every process into its namespaces, trace a published port from the host to nginx and back, see what container root can and cannot reach, and meet each cost with its fix: limits that need systemd, ports below 1024, hidden client addresses, ping, SCTP and overlay networks, and data that plain rm cannot delete."
minutes: 50
objectives:
  - Explain how a user namespace, a subordinate ID range and newuidmap let an ordinary user run dockerd, and work out the host UID of any container UID
  - Set up a rootless daemon with dockerd-rootless-setuptool.sh and dockerd-rootless.sh, with its own configuration, data directory, socket and CLI context
  - Trace what runs where, from RootlessKit's parent and child to slirp4netns and the detached network namespace, and follow a published port to its container
  - Show what container root can and cannot reach on the host, from files and devices to priorities
  - Know each limit of rootless mode and the setting or workaround behind it, then stop, uninstall and remove a rootless daemon and its data
sources:
  - title: Rootless mode
    url: https://docs.docker.com/engine/security/rootless/
  - title: Rootless mode tips
    url: https://docs.docker.com/engine/security/rootless/tips/
  - title: Rootless mode troubleshooting
    url: https://docs.docker.com/engine/security/rootless/troubleshoot/
  - title: UID/GID mapping
    url: https://docs.docker.com/engine/security/rootless/uid-gid-mapping/
resources:
  - title: "Rootless Containers: getting started"
    url: https://rootlesscontaine.rs/getting-started/common/
    kind: guide
    note: "The host settings every rootless container engine needs, distribution by distribution."
  - title: "RootlessKit"
    url: https://github.com/rootless-containers/rootlesskit
    kind: tool
    note: "The tool that creates the user namespace, runs the network driver and forwards published ports into it."
  - title: "slirp4netns"
    url: https://github.com/rootless-containers/slirp4netns
    kind: tool
    note: "The user-space TCP/IP stack behind the namespace's tap0."
  - title: "subuid(5)"
    url: https://man7.org/linux/man-pages/man5/subuid.5.html
    kind: reference
    note: "The format of /etc/subuid and /etc/subgid."
  - title: "user_namespaces(7)"
    url: https://man7.org/linux/man-pages/man7/user_namespaces.7.html
    kind: reference
    note: "ID mappings, the overflow ID, and which capabilities count inside a user namespace."
---

## A daemon that is not root

From [[security]]: `dockerd` runs as root, so whoever can talk to it is root on the host, and root in a container is the host's UID 0. **Rootless mode** runs the daemon *and* its containers as an ordinary user. The docs: "Rootless mode lets you run the Docker daemon and containers as a non-root user to mitigate potential vulnerabilities in the daemon and the container runtime."

The next lesson's `userns-remap` also maps container users to unprivileged ones, but keeps the daemon itself as root. The docs: "This is similar to `userns-remap` mode, except that with `userns-remap` mode, the daemon itself is running with root privileges, whereas in rootless mode, both the daemon and the container are running without root privileges."

This lesson gives a new user, `dev`, a daemon of their own on node1, next to node1's own daemon, which keeps running as root. Everything below was captured on node1, with Docker 29.8.1, RootlessKit 3.1.0, slirp4netns 1.3.3 and kernel 6.12; a few requests come from node2, a second machine on the same network.

## How it works

The trick is a **user namespace**. Inside one, a process can be UID 0 while the kernel knows it as the user outside. **RootlessKit** creates the namespace as that user, and `dockerd`, `containerd` and every container run inside it:

```diagram rootless-mode
```

One UID is not enough for containers: image files belong to other users, and nginx drops to UID 101. The other IDs come from a **subordinate ID range** that root gives the user in `/etc/subuid`, and for groups in `/etc/subgid`:

```plaintext
dev:100000:65536
```

This line lets `dev` map 65,536 IDs, starting at host UID 100000. The docs spell out the rule:

> In rootless mode, container UID `0` is mapped to the host UID of the user running rootless Docker (the result of `id -u`); container UID `n` (for `n >= 1`) is mapped to `subuid + (n - 1)`.

and, for the next lesson's mode:

> In `userns-remap` mode, container UID `0` is mapped to the first subordinate UID listed in `/etc/subuid` for the remap user, and container UID `n` is mapped to `subuid + n`.

"GIDs follow the same rules using `/etc/subgid`." A user may not map IDs they do not own, so two privileged helpers, `newuidmap` and `newgidmap`, write the mapping after checking the range.

```quiz
id: host-uid
question: "`/etc/subuid` has `dev:200000:65536`, and dev runs nginx on a rootless daemon. nginx's workers are UID 101 in the container. Which UID does the host see them as?"
options:
  - text: "101"
    why: That would be a container with no user namespace, as on a rootful daemon.
  - text: "1000, dev's own UID"
    why: Only container UID 0 maps to dev. Every other UID comes from the range.
  - text: "200100"
    correct: true
  - text: "200101"
    why: That is the `userns-remap` rule, start + n. Rootless mode uses start + n − 1, because UID 0 already went to dev.
explain: "Container UID 0 is dev. Every other UID *n* maps to the start of the range plus *n* − 1: 200000 + 101 − 1 = 200100."
```

## What the host needs

The docs list two prerequisites: "You must install `newuidmap` and `newgidmap` on the host. These commands are provided by the `uidmap` package on most distributions", and "`/etc/subuid` and `/etc/subgid` should contain at least 65,536 subordinate UIDs/GIDs for the user."

### The two helpers

As root on node1:

```console runnable
$ ls -l /usr/bin/newuidmap /usr/bin/newgidmap; python3 /root/caps.py /usr/bin/newuidmap /usr/bin/newgidmap /usr/local/bin/rootlesskit /usr/local/bin/dockerd
-rwxr-xr-x    1 root     root         71136 Apr  9 19:19 /usr/bin/newgidmap
-rwxr-xr-x    1 root     root         71136 Apr  9 19:19 /usr/bin/newuidmap
/usr/bin/newuidmap cap_setuid=ep
/usr/bin/newgidmap cap_setgid=ep
/usr/local/bin/rootlesskit no file capabilities
/usr/local/bin/dockerd no file capabilities
```

- **`-rwxr-xr-x … root root`**: no setuid bit. On node1 they come from Alpine's `shadow-subids` package.
- **`/usr/bin/newuidmap cap_setuid=ep`**, **`/usr/bin/newgidmap cap_setgid=ep`**: what they have instead, **file capabilities**: whoever runs `newuidmap` gets `CAP_SETUID` for that program only, permitted (`p`) and effective (`e`) from its first instruction. That is enough to write another process's UID map.
- **`rootlesskit no file capabilities`**, **`dockerd no file capabilities`**: the daemon side gets no privilege at all.

The docs: "Rootless mode does not use binaries with `SETUID` bits or file capabilities, except `newuidmap` and `newgidmap`, which are needed to allow multiple UIDs/GIDs to be used in the user namespace."

`getcap` is not installed on node1, so `/root/caps.py` reads the capabilities straight from the file's `security.capability` extended attribute:

```python
import os, sys
names = {6: 'cap_setgid', 7: 'cap_setuid', 10: 'cap_net_bind_service'}
for path in sys.argv[1:]:
    try:
        raw = os.getxattr(path, 'security.capability')
    except OSError:
        print(path, 'no file capabilities'); continue
    magic = int.from_bytes(raw[0:4], 'little')
    permitted = int.from_bytes(raw[4:8], 'little')
    caps = [names.get(i, str(i)) for i in range(32) if permitted >> i & 1]
    print(path, ','.join(caps) + ('=ep' if magic & 1 else '=p'))
```

- **`raw[0:4]`**: the format version, plus bit 0, set when the capabilities are effective at once.
- **`raw[4:8]`**: the permitted set, one bit per capability: bit 6 is `CAP_SETGID`, bit 7 `CAP_SETUID`.
- No attribute at all means no file capabilities.

### Namespaces allowed, and a range for dev

```console runnable
$ cat /proc/sys/user/max_user_namespaces; cat /proc/sys/kernel/unprivileged_userns_clone
7881
cat: can't open '/proc/sys/kernel/unprivileged_userns_clone': No such file or directory
```

- **`7881`**: from namespaces(7), "a per-user limit on the number of user namespaces that may be created in the user namespace". The setup tool below asks you to raise it only when it is `0`, as RHEL/CentOS 7 shipped it. Too small a value shows up when the daemon starts, as `[rootlesskit:parent] error: failed to start the child: fork/exec /proc/self/exe: no space left on device` (from the docs' troubleshooting page, which suggests `user.max_user_namespaces=28633`).
- **`unprivileged_userns_clone: No such file or directory`**: a switch that only Debian's and Arch's kernels add. Where it exists, it must be `1`.

Now the user:

```console runnable
$ adduser -D dev && id dev && cat /etc/subuid
uid=1000(dev) gid=1000(dev) groups=1000(dev)
dockremap:165536:65536
```

- **`adduser -D dev`**: BusyBox's `adduser`; `-D` sets no password. dev gets UID and GID 1000.
- **`dockremap:165536:65536`**: `/etc/subuid` has a range for `dockremap`, the user the next lesson's `userns-remap` uses, and none for dev yet.

## The setup tool

Docker ships two scripts for rootless mode: **`dockerd-rootless-setuptool.sh`** checks the host and sets things up, and **`dockerd-rootless.sh`** starts the daemon. With Docker's RPM and DEB packages they are in `/usr/bin`, from the `docker-ce-rootless-extras` package; on node1 they are in `/usr/local/bin`, next to `rootlesskit`.

`check` looks at the host for the user who runs it. As root, run it as dev:

```console runnable
$ su - dev -c 'dockerd-rootless-setuptool.sh check'
Switchyard sandbox: a private Docker host.
Nothing here touches your machine.
Work in /root/lab. Reset it from the app.

[ERROR] Missing system requirements. Run the following commands to
[ERROR] install the requirements and run this tool again.
[ERROR] Alternatively iptables checks can be disabled with --skip-iptables .

########## BEGIN ##########
sudo sh -eux <<EOF
# Load nf_tables module
modprobe nf_tables
# Add subuid entry for dev
echo "dev:100000:65536" >> /etc/subuid
# Add subgid entry for dev
echo "dev:100000:65536" >> /etc/subgid
EOF
########## END ##########
```

- The first lines are node1's login banner: `su -` starts a login shell, which prints it. It comes back every time below.
- **`Missing system requirements`**: three, each with the command root would run.
- **`# Add subuid entry for dev`**, **`# Add subgid entry for dev`**: the missing ranges, with a suggested start of `100000`.
- **`# Load nf_tables module`**, **`modprobe nf_tables`**: a false alarm on node1. Do not run it (the sandbox shares its kernel with the machine Docker runs on).

Where the iptables line comes from (from the source, `dockerd-rootless-setuptool.sh`):

```sh
	# instruction: ip_tables module dependency check
	if ! grep -q $iptables_module /proc/modules 2> /dev/null && ! grep -q $iptables_module /lib/modules/$(uname -r)/modules.builtin 2> /dev/null; then
		faced_iptables_error=1
		if [ -z "$OPT_SKIP_IPTABLES" ]; then
			instructions=$(
				cat <<- EOI
					${instructions}
					# Load $iptables_module module
					modprobe $iptables_module
				EOI
			)
		fi
	fi

	# set DOCKERD_ROOTLESS_SH_FLAGS
	if [ -n "$faced_iptables_error" ] && [ -n "$OPT_SKIP_IPTABLES" ]; then
		DOCKERD_ROOTLESS_SH_FLAGS="${DOCKERD_ROOTLESS_SH_FLAGS} --iptables=false"
	fi
```

- **`grep -q $iptables_module /proc/modules`**: loaded modules. **`/lib/modules/$(uname -r)/modules.builtin`**: modules built into the kernel. node1's kernel has `nf_tables` built in, but node1 has no `/lib/modules` to say so, and the check fails. The iptables rules the daemon writes later work.
- **`--skip-iptables`**: drops this instruction, and **`--iptables=false`**: what the tool then suggests passing to the daemon. You do not need it here.

Give dev the ranges, as root, and check again:

```console runnable
$ echo dev:100000:65536 >> /etc/subuid; echo dev:100000:65536 >> /etc/subgid; getsubids dev; getsubids -g dev; su - dev -c 'dockerd-rootless-setuptool.sh check --skip-iptables'
0: dev 100000 65536
0: dev 100000 65536
Switchyard sandbox: a private Docker host.
Nothing here touches your machine.
Work in /root/lab. Reset it from the app.

[INFO] Requirements are satisfied
```

- **`getsubids dev`**, **`getsubids -g dev`**: read the ranges the way the helpers do: entry `0`, user `dev`, start `100000`, count `65536`.
- **`[INFO] Requirements are satisfied`**.

The tool refuses two more situations. Run as root:

```console runnable
$ dockerd-rootless-setuptool.sh check
[ERROR] Refusing to install rootless Docker as the root user
```

And run by a user who can write the rootful daemon's socket, here dev added to the `docker` group for a moment:

```console runnable
$ addgroup dev docker; su dev -c 'dockerd-rootless-setuptool.sh check --skip-iptables'; delgroup dev docker
[ERROR] Aborting because rootful Docker (/var/run/docker.sock) is running and accessible. Set --force to ignore.
```

- **`addgroup dev docker`** … **`delgroup dev docker`**: dev joins the group that owns `/var/run/docker.sock` (mode `srw-rw----`, `root:docker`), and leaves it again.
- **`Aborting because rootful Docker (/var/run/docker.sock) is running and accessible. Set --force to ignore.`**: a member of `docker` is already root by another door, and the tool wants you to notice.

From the source:

```sh
	# User verification: deny running as root
	if [ "$(id -u)" = "0" ]; then
		ERROR "Refusing to install rootless Docker as the root user"
		exit 1
	fi
```

```sh
	# Existing rootful docker verification
	if [ -w /var/run/docker.sock ] && [ -z "$OPT_FORCE" ]; then
		ERROR "Aborting because rootful Docker (/var/run/docker.sock) is running and accessible. Set --force to ignore."
		exit 1
	fi
```

The docs suggest turning the rootful daemon off first, with `sudo systemctl disable --now docker.service docker.socket` and `sudo rm /var/run/docker.sock`: "Should you choose not to shut down the `docker` service and socket, you will need to use the `--force` parameter in the next section." node1 keeps its rootful daemon, and dev cannot write its socket, so no `--force` is needed.

### install

```console runnable
$ su - dev -c 'dockerd-rootless-setuptool.sh install --skip-iptables'; ls -la /home/dev/.docker /home/dev/.docker/run
Switchyard sandbox: a private Docker host.
Nothing here touches your machine.
Work in /root/lab. Reset it from the app.

[INFO] systemd not detected, dockerd-rootless.sh needs to be started manually:

PATH=/usr/local/bin:/sbin:/usr/sbin:$PATH dockerd-rootless.sh  --iptables=false

[INFO] Creating CLI context "rootless"
Successfully created context "rootless"
[INFO] Using CLI context "rootless"
Current context is now "rootless"

[INFO] Make sure the following environment variable(s) are set (or add them to ~/.bashrc):
# WARNING: systemd not found. You have to remove XDG_RUNTIME_DIR manually on every logout.
export XDG_RUNTIME_DIR=/home/dev/.docker/run
export PATH=/usr/local/bin:$PATH

[INFO] Some applications may require the following environment variable too:
export DOCKER_HOST=unix:///home/dev/.docker/run/docker.sock

/home/dev/.docker:
total 4
drwxr-sr-x    4 dev      dev            100 Oct  5 23:04 .
drwxr-sr-x    3 dev      dev             60 Oct  5 23:04 ..
-rw-------    1 dev      dev             47 Oct  5 23:04 config.json
drwxr-sr-x    3 dev      dev             60 Oct  5 23:04 contexts
drwx------    2 dev      dev             40 Oct  5 23:04 run

/home/dev/.docker/run:
total 0
drwx------    2 dev      dev             40 Oct  5 23:04 .
drwxr-sr-x    4 dev      dev            100 Oct  5 23:04 ..
```

- **`systemd not detected, dockerd-rootless.sh needs to be started manually`**: node1 has no systemd. The line under it is how: put `/usr/local/bin` first in `PATH` and run `dockerd-rootless.sh`, with **`--iptables=false`** because the iptables check failed and `--skip-iptables` was given.
- **`Creating CLI context "rootless"`**, **`Using CLI context "rootless"`**: a context for dev's CLI, made the current one.
- **`export XDG_RUNTIME_DIR=/home/dev/.docker/run`**: the directory for the daemon's socket and state, and a warning that dev must clear it themselves.
- **`export DOCKER_HOST=unix:///home/dev/.docker/run/docker.sock`**: for programs that do not read contexts.
- **`config.json`**: dev's CLI configuration, which now names the current context. **`contexts`**: the context's endpoint. **`run`**: the new runtime directory, mode `700`, empty.

`XDG_RUNTIME_DIR` normally comes from systemd's login session, which creates `/run/user/<uid>`. With no systemd, the tool makes its own (from the source):

```sh
	# Validate XDG_RUNTIME_DIR and set XDG_RUNTIME_DIR_CREATED
	if [ -z "${XDG_RUNTIME_DIR:-}" ] || [ ! -w "$XDG_RUNTIME_DIR" ]; then
		if [ -n "$SYSTEMD" ]; then
			ERROR "Aborting because systemd was detected but XDG_RUNTIME_DIR (\"$XDG_RUNTIME_DIR\") is not set, does not exist, or is not writable"
			ERROR "Hint: this could happen if you changed users with 'su' or 'sudo'. To work around this:"
			ERROR "- try again by first running with root privileges 'loginctl enable-linger <user>' where <user> is the unprivileged user and export XDG_RUNTIME_DIR to the value of RuntimePath as shown by 'loginctl show-user <user>'"
			ERROR "- or simply log back in as the desired unprivileged user (ssh works for remote machines, machinectl shell works for local machines)"
			exit 1
		fi
		export XDG_RUNTIME_DIR="$HOME/.docker/run"
		mkdir -p -m 700 "$XDG_RUNTIME_DIR"
		XDG_RUNTIME_DIR_CREATED=1
	fi

```

On a host with systemd, `install` writes a user unit instead. From the docs:

```plaintext
[INFO] Creating /home/testuser/.config/systemd/user/docker.service
...
[INFO] Installed docker.service successfully.
[INFO] To control docker.service, run: `systemctl --user (start|stop|restart) docker.service`
[INFO] To run docker.service on system startup, run: `sudo loginctl enable-linger testuser`
```

- **`systemctl --user`**: the user's own systemd, which starts, stops and restarts the daemon from then on.
- **`loginctl enable-linger`**: starts the user's systemd at boot and keeps it running without a login, so the daemon does too.

The docs: "Starting Rootless Docker as a systemd-wide service (`/etc/systemd/system/docker.service`) is not supported, even with the `User=` directive."

Without packages, the docs point to Docker's script at `https://get.docker.com/rootless`: "The binaries will be installed at `~/bin`." It runs `install` itself, and uninstalling means deleting the binaries from there. "Since static packages are not available for `s390x`, hence it is not supported for `s390x`." Some distributions need more first. One example from the docs: "Ubuntu 24.04 and later enables restricted unprivileged user namespaces by default, which prevents unprivileged processes in creating user namespaces unless an AppArmor profile is configured to allow programs to use unprivileged user namespaces." The `docker-ce-rootless-extras` package brings that profile for `rootlesskit`; with the script, you add it by hand.

## Start the daemon

Run as `su - dev` would, with nothing else set up:

```console runnable
$ su - dev -c 'dockerd-rootless.sh'
Switchyard sandbox: a private Docker host.
Nothing here touches your machine.
Work in /root/lab. Reset it from the app.

+ '[' -w  ]
+ echo 'XDG_RUNTIME_DIR needs to be set and writable'
XDG_RUNTIME_DIR needs to be set and writable
+ exit 1
```

- **`+ '[' -w  ]`**: `dockerd-rootless.sh` runs with `set -e -x`, so every command it runs is printed with a `+`. This one tests whether `XDG_RUNTIME_DIR` is writable, and the variable is empty.
- **`XDG_RUNTIME_DIR needs to be set and writable`**: a login shell from `su` has no `XDG_RUNTIME_DIR`. Export the one `install` printed.

The script's own checks (from the source, `dockerd-rootless.sh`):

```sh
if ! [ -w "$XDG_RUNTIME_DIR" ]; then
	echo "XDG_RUNTIME_DIR needs to be set and writable"
	exit 1
fi
if ! [ -d "$HOME" ]; then
	echo "HOME needs to be set and exist."
	exit 1
fi
```

The daemon reads its configuration from `~/.config/docker/daemon.json`, not `/etc/docker/daemon.json`. The docs: "The daemon config dir is set to `~/.config/docker` by default. This directory is different from `~/.docker` that is used by the client." Give it the sandbox's mirror, as root:

```console runnable
$ mkdir -p /home/dev/.config/docker; echo '{"registry-mirrors": ["http://mirror:5000"]}' > /home/dev/.config/docker/daemon.json; chown -R dev: /home/dev/.config; cat /home/dev/.config/docker/daemon.json
{"registry-mirrors": ["http://mirror:5000"]}
```

Then start it as dev, in the background, and wait for it to answer:

```console runnable
$ su - dev -c 'export XDG_RUNTIME_DIR=$HOME/.docker/run; nohup dockerd-rootless.sh > ~/dockerd.log 2>&1 &'; su - dev -c 'for i in $(seq 60); do docker info >/dev/null 2>&1 && break; sleep 1; done; echo "up after $i s"'; grep '^+ exec' /home/dev/dockerd.log
Switchyard sandbox: a private Docker host.
Nothing here touches your machine.
Work in /root/lab. Reset it from the app.

Switchyard sandbox: a private Docker host.
Nothing here touches your machine.
Work in /root/lab. Reset it from the app.

up after 2 s
+ exec rootlesskit '--state-dir=/home/dev/.docker/run/dockerd-rootless' '--net=slirp4netns' '--mtu=65520' '--slirp4netns-sandbox=auto' '--slirp4netns-seccomp=auto' --disable-host-loopback '--port-driver=builtin' '--copy-up=/etc' '--copy-up=/run' '--propagation=rslave' --detach-netns /usr/local/bin/dockerd-rootless.sh
+ exec dockerd
```

- **`nohup dockerd-rootless.sh > ~/dockerd.log 2>&1 &`**: keeps the daemon running after the `su` session ends, with its output in a file.
- **`for i in $(seq 60); do docker info … && break; sleep 1; done`**: a second session waits until the daemon answers. **`up after 2 s`**.
- **`grep '^+ exec' /home/dev/dockerd.log`**: the two `exec` lines from the script's trace.

The first `exec` is the script starting RootlessKit and handing it the script itself. Every flag, from the source:

```sh
: "${DOCKERD_ROOTLESS_ROOTLESSKIT_STATE_DIR:=$XDG_RUNTIME_DIR/dockerd-rootless}"
: "${DOCKERD_ROOTLESS_ROOTLESSKIT_NET:=}"
: "${DOCKERD_ROOTLESS_ROOTLESSKIT_MTU:=}"
: "${DOCKERD_ROOTLESS_ROOTLESSKIT_PORT_DRIVER:=}"
: "${DOCKERD_ROOTLESS_ROOTLESSKIT_SLIRP4NETNS_SANDBOX:=auto}"
: "${DOCKERD_ROOTLESS_ROOTLESSKIT_SLIRP4NETNS_SECCOMP:=auto}"
: "${DOCKERD_ROOTLESS_ROOTLESSKIT_DISABLE_HOST_LOOPBACK:=}"
: "${DOCKERD_ROOTLESS_ROOTLESSKIT_DETACH_NETNS:=true}"
```

```sh
if [ -z "$net" ]; then
	if command -v slirp4netns > /dev/null 2>&1; then
		# If --netns-type is present in --help, slirp4netns is >= v0.4.0.
		if slirp4netns --help | grep -qw -- --netns-type; then
			net=slirp4netns
		else
			echo "slirp4netns found but seems older than v0.4.0. Checking for other network drivers."
		fi
	fi
	if [ -z "$net" ]; then
		if command -v pasta > /dev/null 2>&1; then
			net=pasta
		fi
	fi
	if [ -z "$net" ]; then
		if command -v vpnkit > /dev/null 2>&1; then
			net=vpnkit
		fi
	fi
	if [ -z "$net" ]; then
		net=gvisor-tap-vsock
	fi
fi
if [ "$net" = host ]; then
	echo "Unsupported RootlessKit network driver: $net"
	exit 1
fi
if [ -z "$mtu" ]; then
	case "$net" in
		slirp4netns | pasta | gvisor-tap-vsock)
			mtu=65520
			;;
		*)
			mtu=1500
			;;
	esac
fi
if [ -z "$port_driver" ]; then
	if [ "$net" = pasta ]; then
		port_driver=implicit
	else
		port_driver=builtin
	fi
fi
```

```sh
	exec $rootlesskit \
		--state-dir=$DOCKERD_ROOTLESS_ROOTLESSKIT_STATE_DIR \
		--net=$net --mtu=$mtu \
		--slirp4netns-sandbox=$DOCKERD_ROOTLESS_ROOTLESSKIT_SLIRP4NETNS_SANDBOX \
		--slirp4netns-seccomp=$DOCKERD_ROOTLESS_ROOTLESSKIT_SLIRP4NETNS_SECCOMP \
		$host_loopback --port-driver=$port_driver \
		--copy-up=/etc --copy-up=/run \
		--propagation=rslave \
		$DOCKERD_ROOTLESS_ROOTLESSKIT_FLAGS \
		"$0" "$@"
```

| Flag | From | What it does |
|:--|:--|:--|
| `--state-dir=/home/dev/.docker/run/dockerd-rootless` | `$XDG_RUNTIME_DIR/dockerd-rootless` | RootlessKit's own files, read below |
| `--net=slirp4netns` | slirp4netns is installed | a network namespace whose traffic slirp4netns carries in user space. Without slirp4netns, the script tries `pasta`, then `vpnkit`, then `gvisor-tap-vsock` |
| `--mtu=65520` | the default for slirp4netns, pasta and gvisor-tap-vsock | a large MTU, fewer packets through the user-space stack |
| `--slirp4netns-sandbox=auto`, `--slirp4netns-seccomp=auto` | the script's defaults | confine slirp4netns with its sandbox and a seccomp filter when the host supports them; `rootlesskit --help` calls both experimental, and the `ps` line below shows `--enable-seccomp` |
| `--disable-host-loopback` | `DOCKERD_ROOTLESS_ROOTLESSKIT_DISABLE_HOST_LOOPBACK` not `false` | the namespace may not reach `127.0.0.1` on the host, "including via 10.0.2.2, in the case of slirp4netns" (the script's comment) |
| `--port-driver=builtin` | any network driver but pasta | RootlessKit itself listens on published ports |
| `--copy-up=/etc`, `--copy-up=/run` | always | writable copies of `/etc` and `/run` in the daemon's mount namespace, read below |
| `--propagation=rslave` | always | mounts made on the host later still reach the daemon's mount namespace |
| `--detach-netns` | `DOCKERD_ROOTLESS_ROOTLESSKIT_DETACH_NETNS`, `true` by default | the daemon stays in the host's network namespace, and the containers get one of their own, below |
| `/usr/local/bin/dockerd-rootless.sh` | `"$0" "$@"` | the script again, run inside the namespaces |

Each one can be changed with the environment variable in the second column, or with extra flags in `DOCKERD_ROOTLESS_ROOTLESSKIT_FLAGS`. The second `exec` is the script inside RootlessKit, now as root of the new user namespace (from the source):

```sh
	netns="/proc/self/ns/net"
	case "$DOCKERD_ROOTLESS_ROOTLESSKIT_DETACH_NETNS" in
		1 | true)
			netns="$ROOTLESSKIT_STATE_DIR/netns"
			;;
	esac
	# When running with --firewall-backend=nftables, IP forwarding needs to be enabled
	# because the daemon won't enable it. IP forwarding is harmless in the rootless
	# netns, there's only a single external interface and only Docker uses the netns.
	# So, always enable IPv4 and IPv6 forwarding. But ignore failure to enable IPv6
	# forwarding, for hosts with IPv6 disabled.
	nsenter -n"$netns" sysctl -w net.ipv4.ip_forward=1
	nsenter -n"$netns" sysctl -w net.ipv6.conf.all.forwarding=1 || true

	exec "$dockerd" "$@"
```

- **`nsenter -n"$netns" sysctl -w net.ipv4.ip_forward=1`**: turns on forwarding in the containers' network namespace, which with `--detach-netns` is the file `$ROOTLESSKIT_STATE_DIR/netns`.
- **`exec "$dockerd" "$@"`**: `dockerd`, with whatever arguments the script got; here none.

## What runs, and where

```console runnable
$ ps -u dev -o user,pid,ppid,args | cut -c1-150
USER       PID  PPID COMMAND
dev       6443     1 rootlesskit --state-dir=/home/dev/.docker/run/dockerd-rootless --net=slirp4netns --mtu=65520 --slirp4netns-sandbox=auto --slirp4n
dev       6469  6443 /proc/self/exe --state-dir=/home/dev/.docker/run/dockerd-rootless --net=slirp4netns --mtu=65520 --slirp4netns-sandbox=auto --slir
dev       6535  6443 slirp4netns --mtu 65520 -r 3 --disable-host-loopback --enable-seccomp --userns-path=/proc/6469/ns/user --netns-type=path /proc/64
dev       6545  6469 dockerd
dev       6570  6545 /usr/local/bin/containerd --config /home/dev/.docker/run/docker/containerd/containerd.toml
```

- **`rootlesskit` (6443)**: the parent, adopted by PID 1 once the `su` session ended. It runs in node1's namespaces.
- **`/proc/self/exe` (6469)**: RootlessKit's child, the same binary run again, in the new namespaces. Its process ID is in the state directory as `child_pid`.
- **`slirp4netns` (6535)**: started by the parent, and handed the child's user and network namespaces (`--userns-path=/proc/6469/ns/user`, `--netns-type=path`), where it creates the interface `tap0`. The process itself stays in node1's namespaces, and turns the packets that reach `tap0` into ordinary sockets on node1.
- **`dockerd` (6545)**, **`containerd` (6570)**: the daemon, with its own containerd and a config in the runtime directory.

All of them run as `dev`. Their namespaces, against node1's own (PID 1 in the node):

```console runnable
$ c=$(cat /home/dev/.docker/run/dockerd-rootless/child_pid); for ns in user mnt net; do echo "$ns: node $(readlink /proc/1/ns/$ns) child $(readlink /proc/$c/ns/$ns)"; done; cat /proc/$c/uid_map /proc/$c/gid_map
user: node user:[4026531837] child user:[4026533784]
mnt: node mnt:[4026533373] child mnt:[4026533785]
net: node net:[4026533378] child net:[4026533786]
         0       1000          1
         1     100000      65536
         0       1000          1
         1     100000      65536
```

- **`user:[4026533784]`**, **`mnt:[4026533785]`**, **`net:[4026533786]`**: the child has a user, mount and network namespace of its own.
- **`0 1000 1`**: UID 0 in the namespace is UID 1000, dev, outside; one ID. **`1 100000 65536`**: UIDs 1 to 65536 are 100000 to 165535. The same for groups. The docs' rule, written out by `newuidmap` and `newgidmap`.

Now the network namespace of each process, as dev:

```console runnable
$ for p in $(pgrep -u dev docker-proxy) $(cat $XDG_RUNTIME_DIR/dockerd-rootless/child_pid) $(cat $XDG_RUNTIME_DIR/docker.pid) $$; do echo "$p $(cat /proc/$p/comm) $(readlink /proc/$p/ns/net)"; done
7498 docker-proxy net:[4026533786]
7504 docker-proxy net:[4026533786]
6469 exe net:[4026533786]
6545 dockerd net:[4026533378]
10107 sh net:[4026533378]
```

- **`docker-proxy`** (two of them, below) and **`exe`**, the child: `net:[4026533786]`, the new namespace.
- **`dockerd`**: **`net:[4026533378]`**, node1's own, the same as PID 1 above, and as dev's shell (**`sh`**).

That is `--detach-netns`. The daemon keeps node1's network, so pulls, pushes and builds do not go through slirp4netns, and the containers get the detached namespace. The script's comment (from the source):

```sh
# * DOCKERD_ROOTLESS_ROOTLESSKIT_DETACH_NETNS=(true|false): whether to launch rootlesskit with the "detach-netns" mode.
#   The "detached-netns" mode accelerates `docker (pull|push|build)` and enables `docker run --net=host`
#   Defaults to "true". Set this to false only when facing a compatibility issue.
```

```diagram rootless-network
```

The docs' troubleshooting page still says "The `dockerd-rootless.sh` script executes `dockerd` in its own user, mount, and network namespaces." With `--detach-netns`, the user and mount namespaces are its own and the network is node1's. To set up a container's network, the daemon runs that work on a thread of its own, which enters the detached namespace (from the source, moby `daemon/internal/rootless/rootless_linux.go`):

```go
// RunInNetNS runs f in the detached network namespace if one is
// configured, otherwise runs f directly. The function is executed on a
// dedicated OS thread that is discarded after use, because setns back to the
// host network namespace fails with EPERM in rootless mode (the host netns is
// owned by the initial user namespace where the daemon lacks CAP_SYS_ADMIN).
func RunInNetNS(nsPath string, f func() error) error {
```

- **`setns back to the host network namespace fails with EPERM`**: once a thread is in the detached namespace, it cannot come back: node1's network namespace belongs to the initial user namespace, where dev has no privilege. The thread is thrown away instead. The same rule breaks a debugging command from the docs, below.

### The runtime directory

```console runnable
$ ls -l /home/dev/.docker/run /home/dev/.docker/run/dockerd-rootless
/home/dev/.docker/run:
total 4
drwx-----T    4 dev      dev            100 Oct  5 23:04 docker
-rw-r--r-T    1 dev      dev              4 Oct  5 23:04 docker.pid
srw-rw---T    1 dev      102374           0 Oct  5 23:04 docker.sock
drwxr-xr-x    2 dev      dev            200 Oct  5 23:04 dockerd-rootless
drwx-----T    2 dev      dev             40 Oct  5 23:04 runc

/home/dev/.docker/run/dockerd-rootless:
total 12
srwxr-xr-x    1 dev      dev              0 Oct  5 23:04 api.sock
-r--r--r--    1 dev      dev              4 Oct  5 23:04 child_pid
-rw-r--r--    1 dev      dev            192 Oct  5 23:04 hosts
-rw-------    1 dev      dev              0 Oct  5 23:04 lock
-r--------    1 dev      dev              0 Oct  5 23:04 netns
-rw-r--r--    1 dev      dev             20 Oct  5 23:04 resolv.conf
```

- **`docker`**: the daemon's exec root, the runtime state Docker keeps in `/var/run/docker` when rootful. **`runc`**: runc's state.
- **`docker.pid`**: the daemon's process ID, `6545`.
- **`docker.sock`**: the API socket, owned by dev and group **`102374`**. The daemon gives its socket to the group `docker`, as a rootful daemon does. node1's `/etc/group` has `docker` as GID 2375, and inside dev's namespace GID 2375 is node1's 100000 + 2375 − 1 = 102374. Mode `rw-rw----` keeps everyone else out.
- **`T`**, the sticky bit, on everything the daemon created. The XDG Base Directory specification lets the system clean up files in a runtime directory unless they are touched regularly or have the sticky bit, so the daemon sets it (from the source, moby `daemon/command/daemon.go`):

```go
	if cli.Config.IsRootless() {
		log.G(ctx).Warn("Running in rootless mode. This mode has feature limitations.")
		if rootless.RunningWithRootlessKit() {
			log.G(ctx).Info("Running with RootlessKit integration")
		}

		// Set sticky bit if XDG_RUNTIME_DIR is set && the file is actually under XDG_RUNTIME_DIR
		if _, err := homedir.StickRuntimeDirContents(potentiallyUnderRuntimeDir); err != nil {
			// StickRuntimeDirContents returns nil error if XDG_RUNTIME_DIR is just unset
			log.G(ctx).WithError(err).Warn("cannot set sticky bit on files under XDG_RUNTIME_DIR")
		}
	}
```

- **`dockerd-rootless`**: RootlessKit's state directory. **`api.sock`**: its own API, used below. **`child_pid`**: `6469`. **`hosts`** and **`resolv.conf`**: files it made for the namespace. **`lock`**: one RootlessKit per directory. **`netns`**: the detached network namespace is mounted on this file inside the daemon's mount namespace; from node1's mount namespace it is an empty file.

## What docker info says

```console runnable
$ docker info 2>&1 | awk '/^ [A-Z]/{keep=/^ (Server Version|Storage Driver|Cgroup Driver|Cgroup Version|CDI spec directories|Security Options|Docker Root Dir|Registry Mirrors|Firewall Backend)/} /^WARNING/{keep=1} keep'
 Server Version: 29.8.1
 Storage Driver: overlayfs
  driver-type: io.containerd.snapshotter.v1
 Cgroup Driver: none
 Cgroup Version: 2
 CDI spec directories:
  /etc/cdi
  /var/run/cdi
  /home/dev/.config/cdi
  /home/dev/.docker/run/cdi
 Security Options:
  seccomp
   Profile: builtin
  rootless
  cgroupns
 Docker Root Dir: /home/dev/.local/share/docker
 Registry Mirrors:
  http://mirror:5000/
 Firewall Backend: iptables
  EnableUserlandProxy: true
  UserlandProxyPath: /usr/local/bin/docker-proxy

WARNING: Running in rootless-mode without cgroups. Systemd is required to enable cgroups in rootless-mode.
```

- **`Storage Driver: overlayfs`**, **`driver-type: io.containerd.snapshotter.v1`**: containerd's overlay snapshotter, as on a rootful daemon. The docs list the drivers rootless mode supports: "`overlay2` (only if running with kernel 5.11 or later)", `fuse-overlayfs`, `btrfs` and `vfs`. node1's kernel is 6.12.
- **`Cgroup Driver: none`**: no resource limits, below.
- **`CDI spec directories`**: two of dev's own, `~/.config/cdi` and `$XDG_RUNTIME_DIR/cdi`, after the system ones.
- **`Security Options: … rootless … cgroupns`**: the daemon knows it is rootless, and gives each container a cgroup namespace. The docs' example shows the same list.
- **`Docker Root Dir: /home/dev/.local/share/docker`**: images, containers and volumes. The docs: "The data dir is set to `~/.local/share/docker` by default. The data dir should not be on NFS."
- **`Registry Mirrors: http://mirror:5000/`**: from `~/.config/docker/daemon.json`.
- **`EnableUserlandProxy: true`**: `docker-proxy` handles published ports; that matters below.
- **`WARNING: Running in rootless-mode without cgroups. Systemd is required to enable cgroups in rootless-mode.`**

dev's contexts, and the data directory:

```console runnable
$ su - dev -c 'docker context ls'; ls /home/dev/.local/share/docker
Switchyard sandbox: a private Docker host.
Nothing here touches your machine.
Work in /root/lab. Reset it from the app.

NAME         DESCRIPTION                               DOCKER ENDPOINT                            ERROR
default      Current DOCKER_HOST based configuration   unix:///var/run/docker.sock
rootless *   Rootless mode                             unix:///home/dev/.docker/run/docker.sock
buildkit
containerd
containers
engine-id
image
network
plugins
runtimes
swarm
tmp
volumes
```

- **`rootless *`**: the current context, at dev's socket. **`default`** still points at `/var/run/docker.sock`: `docker --context default` reaches node1's rootful daemon, which dev may not use.
- **`buildkit`**, **`containerd`**, **`containers`**, **`image`**, **`volumes`** …: the layout of `/var/lib/docker`, in dev's home.

## Root in a container

From here on, commands marked as dev's run in dev's login shell (`su - dev`), with `export XDG_RUNTIME_DIR=$HOME/.docker/run`. dev's CLI uses the `rootless` context, so plain `docker` reaches dev's daemon. The images came through the mirror with `docker pull`.

A container, as dev:

```console runnable
$ docker run --rm alpine:3.22 sh -c 'id; cat /proc/self/uid_map /proc/self/gid_map'
uid=0(root) gid=0(root) groups=0(root),0(root),1(bin),2(daemon),3(sys),4(adm),6(disk),10(wheel),11(floppy),20(dialout),26(tape),27(video)
         0       1000          1
         1     100000      65536
         0       1000          1
         1     100000      65536
```

- **`uid=0(root) gid=0(root)`**: root, as in any container.
- **`0 1000 1`**, **`1 100000 65536`**: the same map as RootlessKit's child. The containers run in that user namespace, so container root is dev.

nginx, as dev, and the first difference from a rootful daemon:

```console runnable
$ docker run -d --name web -p 8081:80 nginx:alpine; sleep 1; docker top web -o user,pid,args
072cf8938c92714f892580656c3ec76e309f68974e1e91d1ed720ea265483874
Error response from daemon: runc did not terminate successfully: exit status 1: unable to get all container pids: lstat /sys/fs/cgroup/072cf8938c92714f892580656c3ec76e309f68974e1e91d1ed720ea265483874: no such file or directory
```

- The container ID: `web` is running.
- **`unable to get all container pids: lstat /sys/fs/cgroup/072cf893…: no such file or directory`**: `docker top` asks runc for the container's processes, and runc looks for them in the container's cgroup. Without cgroups (below), there is none.

`ps` on node1 sees them, as root:

```console runnable
$ ps -eo user,pid,ppid,args | grep -E '[n]ginx|[c]ontainerd-shim' | cut -c1-110
dev       7451     1 /usr/local/bin/containerd-shim-runc-v2 -namespace moby -id 072cf8938c92714f892580656c3ec7
dev       7473  7451 nginx: master process nginx -g daemon off;
100100    7544  7473 nginx: worker process
100100    7545  7473 nginx: worker process
100100    7546  7473 nginx: worker process
100100    7547  7473 nginx: worker process
```

- **`dev … containerd-shim-runc-v2`**: the shim, dev's.
- **`dev … nginx: master process`**: container root, as dev.
- **`100100 … nginx: worker process`**: nginx's workers run as UID 101 in the container: 100000 + 101 − 1. No user on node1 has that UID, so `ps` prints the number.

### Files in a bind mount

dev makes a directory and a file, and a container writes two more, one as root and one handed to UID 1000:

```console runnable
$ mkdir share; touch share/by-dev; docker run --rm -v ~/share:/share alpine:3.22 sh -c 'touch /share/by-root; touch /share/by-1000; chown 1000:1000 /share/by-1000; ls -ln /share'
total 0
-rw-r--r--    1 1000     1000             0 Oct  5 23:10 by-1000
-rw-r--r--    1 0        0                0 Oct  5 23:10 by-dev
-rw-r--r--    1 0        0                0 Oct  5 23:10 by-root
```

- **`by-dev`**, owned by dev on the host: **`0 0`** in the container. The docs: "in rootless mode, files owned by your host user appear as owned by `root` inside the container."
- **`by-root`**: made by container root, `0 0`.
- **`by-1000`**: `chown 1000:1000` worked, because container root has `CAP_CHOWN` over the IDs the namespace maps.

The same directory from node1, as dev:

```console runnable
$ ls -ln share; echo hi >> share/by-1000
total 0
-rw-r--r--    1 100999   100999           0 Oct  5 23:10 by-1000
-rw-r--r--    1 1000     1000             0 Oct  5 23:10 by-dev
-rw-r--r--    1 1000     1000             0 Oct  5 23:10 by-root
sh: can't create share/by-1000: Permission denied
```

- **`by-root`**: **`1000`**, dev's own file. What container root writes, dev owns.
- **`by-1000`**: **`100999`**, 100000 + 1000 − 1, a UID dev does not have outside the namespace.
- **`can't create share/by-1000: Permission denied`**: so dev cannot write it. A container that runs as a non-root user leaves files like this in every bind mount and volume.

The view from inside the namespace, without starting a container:

```console runnable
$ nsenter -U --preserve-credentials -t $(cat $XDG_RUNTIME_DIR/dockerd-rootless/child_pid) ls -ln share
total 0
-rw-r--r--    1 1000     1000             0 Oct  5 23:10 by-1000
-rw-r--r--    1 0        0                0 Oct  5 23:10 by-dev
-rw-r--r--    1 0        0                0 Oct  5 23:10 by-root
```

- **`nsenter -U --preserve-credentials -t <child_pid>`**: join only the user namespace of RootlessKit's child. **`--preserve-credentials`** keeps dev's own IDs instead of switching to 0 in the namespace; dev is UID 0 there anyway.
- The daemon's view: **`by-1000`** is `1000`, and dev's files are `0`.

### node1's own files

Mount node1's `/etc` into a container, as dev:

```console runnable
$ docker run --rm -v /etc:/hostetc:ro alpine:3.22 sh -c 'ls -ln /hostetc/shadow /hostetc/passwd; head -c 40 /hostetc/shadow'
lrwxrwxrwx    1 0        0               20 Oct  5 23:04 /hostetc/passwd -> .ro2737290364/passwd
lrwxrwxrwx    1 0        0               20 Oct  5 23:04 /hostetc/shadow -> .ro2737290364/shadow
head: /hostetc/shadow: Permission denied
```

- **`passwd -> .ro2737290364/passwd`**: symlinks. The daemon resolved `/etc` in its own mount namespace, where RootlessKit's `--copy-up=/etc` replaced it.
- **`head: /hostetc/shadow: Permission denied`**: read below.

The daemon's `/etc`, as dev, by joining its user and mount namespaces:

```console runnable
$ nsenter -U --preserve-credentials -m -t $(cat $XDG_RUNTIME_DIR/docker.pid) ls -la /etc | head -5
total 16
drwxrwxrwt    4 root     root          1320 Oct  5 23:04 .
drwxr-xr-x    1 nobody   nobody        4096 Oct  5 23:13 ..
drwxr-xr-x    1 nobody   nobody        4096 Oct  5 23:04 .ro2737290364
lrwxrwxrwx    1 root     root            28 Oct  5 23:04 alpine-release -> .ro2737290364/alpine-release
```

- **`drwxrwxrwt root root … .`**: a fresh `tmpfs`, owned by dev (root in the namespace).
- **`.ro2737290364`**, owned by **`nobody`**: node1's real `/etc`, bind-mounted read-only. Its owner, node1's root, is not mapped in the namespace, and an unmapped ID shows as the overflow ID, 65534.
- **`alpine-release -> .ro2737290364/alpine-release`**: one symlink per entry. The daemon can delete or replace any of them without touching node1's files. From `rootlesskit --help`: `--copy-up` will "mount a filesystem and copy-up the contents. e.g. "--copy-up=/etc" (typically required for non-host network)", in the mode `tmpfs+symlink`.

Why the script copies up `/etc` and `/run` (from the source, `dockerd-rootless.sh`):

```sh
	# Re-exec the script via RootlessKit, so as to create unprivileged {user,mount,network} namespaces.
	#
	# --copy-up allows removing/creating files in the directories by creating tmpfs and symlinks
	# * /etc: copy-up is required so as to prevent `/etc/resolv.conf` in the
	#         namespace from being unexpectedly unmounted when `/etc/resolv.conf` is recreated on the host
	#         (by either systemd-networkd or NetworkManager)
	# * /run: copy-up is required so that we can create /run/docker (hardcoded for plugins) in our namespace
```

Following the symlinks (`ls -L`), as dev:

```console runnable
$ docker run --rm -v /etc:/hostetc:ro alpine:3.22 sh -c 'ls -lnL /hostetc/shadow /hostetc/passwd; head -c 40 /hostetc/shadow'
-rw-r--r--    1 65534    65534          788 Oct  5 23:04 /hostetc/passwd
-rw-r-----    1 65534    65534          316 Oct  5 23:04 /hostetc/shadow
head: /hostetc/shadow: Permission denied
```

- **`65534 65534`**: root's files, owned by the overflow ID. user_namespaces(7): "an unmapped user ID is converted to the overflow user ID (group ID); the default value for the overflow user ID (group ID) is 65534."
- **`head: /hostetc/shadow: Permission denied`**: `shadow` is `rw-r-----`, owner and group node1's root (`0 0` there). Container root is dev, and dev may not read it. Capabilities do not help either: user_namespaces(7) lets a capability bypass file permissions only when "the file's user ID and group ID both have valid mappings in the user namespace", and node1's 0 has none in dev's.

### Capabilities, and what they cannot reach

`--privileged`, as dev:

```console runnable
$ docker run --rm --privileged alpine:3.22 sh -c 'grep CapEff /proc/self/status; mount -t tmpfs lab /mnt && echo tmpfs mounted; mknod /tmp/null c 1 3 && echo mknod worked'
CapEff:	000001ffffffffff
tmpfs mounted
mknod: /tmp/null: Operation not permitted
```

- **`CapEff: 000001ffffffffff`**: all 41 capabilities, bits 0 to 40.
- **`tmpfs mounted`**: the container's mount namespace belongs to dev's user namespace, so `CAP_SYS_ADMIN` there allows mounting a `tmpfs`.
- **`mknod: /tmp/null: Operation not permitted`**: a device node is not. user_namespaces(7): "there are many privileged operations that affect resources that are not associated with any namespace type, for example, changing the system (i.e., calendar) time (governed by CAP_SYS_TIME), loading a kernel module (governed by CAP_SYS_MODULE), and creating a device (governed by CAP_MKNOD). Only a process with privileges in the initial user namespace can perform such operations."

A smaller case: a negative nice value, which needs `CAP_SYS_NICE`. As dev:

```console runnable
$ docker run --rm --cap-add SYS_NICE alpine:3.22 nice -n -5 true; docker run --rm --cap-add SYS_NICE alpine:3.22 nice -n 5 true && echo nice 5 worked
nice: setpriority(-5): Permission denied
nice 5 worked
```

- **`nice: setpriority(-5): Permission denied`**: with `--cap-add SYS_NICE`. Raising a process's priority affects every process on the machine, so the kernel checks the capability against the initial user namespace.
- **`nice 5 worked`**: lowering the priority needs nothing.

The same command on node1's rootful daemon, as root:

```console runnable
$ docker run --rm --cap-add SYS_NICE alpine:3.22 sh -c 'nice -n -5 true && echo nice -5 worked as rootful root'
nice -5 worked as rootful root
```

The docs: "Capabilities added with `--cap-add` apply only to resources governed by the container's user namespace. They don't grant privileges over host or other global resources. As a result, operations that require capabilities in the initial user namespace can still fail."

## Who can reach dev's daemon

As root on node1:

```console runnable
$ docker ps --format '{{.Names}}'; DOCKER_HOST=unix:///home/dev/.docker/run/docker.sock docker ps --format '{{.Names}} {{.Ports}}'
web 0.0.0.0:8081->80/tcp, [::]:8081->80/tcp
```

- **`docker ps`**: node1's rootful daemon. It prints nothing: `web` is not there.
- **`DOCKER_HOST=unix:///home/dev/.docker/run/docker.sock docker ps`**: dev's daemon, and **`web`**. Root can open any socket.

Rootless mode limits what dev's daemon can do to the host. It does nothing about who can use dev's daemon: dev, and root. Anyone who gets dev's account gets every container, image and volume of dev's, and container root is dev, so a container can do whatever dev can: read dev's files, use dev's SSH keys, reach dev's other sockets. Protect the account like any other.

### Over TCP

The docs' tip for a TCP socket starts the daemon with an extra RootlessKit flag, so that RootlessKit forwards the port into its namespace:

```bash
DOCKERD_ROOTLESS_ROOTLESSKIT_FLAGS="-p 0.0.0.0:2376:2376/tcp" \
  dockerd-rootless.sh \
  -H tcp://0.0.0.0:2376 \
  --tlsverify --tlscacert=ca.pem --tlscert=cert.pem --tlskey=key.pem
```

- **`DOCKERD_ROOTLESS_ROOTLESSKIT_FLAGS`**: extra flags the script passes to `rootlesskit`. **`-p 0.0.0.0:2376:2376/tcp`**: RootlessKit listens on the host's port 2376 and delivers into the namespace.
- **`-H tcp://0.0.0.0:2376`**, **`--tlsverify`** and the three files: the daemon's own TCP socket, with TLS client certificates, as [[contexts-api-and-plugins]] sets up for a rootful daemon.

The same on node1's loopback address, without TLS for the test, as dev:

```console runnable
$ DOCKERD_ROOTLESS_ROOTLESSKIT_FLAGS='-p 127.0.0.1:2376:2376/tcp' nohup dockerd-rootless.sh -H unix:///home/dev/.docker/run/docker.sock -H tcp://127.0.0.1:2376 --tls=false > ~/dockerd.log 2>&1 & sleep 20; grep -E 'level=(error|fatal)|address already in use' ~/dockerd.log | cut -c1-260 | head -5; pgrep -u dev -l 'rootlesskit|dockerd' || echo 'nothing running'
time="2026-10-06T00:04:38.420682587Z" level=info msg="Daemon shutdown complete" error="failed to load listeners: listen tcp 127.0.0.1:2376: bind: address already in use"
failed to load listeners: listen tcp 127.0.0.1:2376: bind: address already in use
nothing running
```

- **`failed to load listeners: listen tcp 127.0.0.1:2376: bind: address already in use`**: RootlessKit took 2376 first. With `--detach-netns`, dockerd is in node1's own network namespace, so its `-H tcp://` listener wants the same address on the same host.
- **`nothing running`**: dockerd gave up, and RootlessKit exited with it.

```console runnable
$ ss -ltnp | grep ':2376 ' || echo 'nothing on 2376'
nothing on 2376
```

Without the RootlessKit flag:

```console runnable
$ kill $(cat $XDG_RUNTIME_DIR/docker.pid) 2>/dev/null; pkill -u dev rootlesskit; sleep 3; nohup dockerd-rootless.sh -H unix:///home/dev/.docker/run/docker.sock -H tcp://127.0.0.1:2376 --tls=false > ~/dockerd.log 2>&1 & for i in $(seq 60); do docker -H tcp://127.0.0.1:2376 info >/dev/null 2>&1 && break; sleep 1; done; docker -H tcp://127.0.0.1:2376 info -f '{{.SecurityOptions}}'; grep -o 'Binding to IP address without --tlsverify is insecure[^"]*' ~/dockerd.log | head -1
cat: can't open '/home/dev/.docker/run/docker.pid': No such file or directory
[name=seccomp,profile=builtin name=rootless name=cgroupns]
Binding to IP address without --tlsverify is insecure and gives root access on this machine to everyone who has access to your network.
```

- **`cat: can't open '/home/dev/.docker/run/docker.pid'`**: the first daemon left nothing to kill.
- **`name=rootless`**: dev's daemon answers on `tcp://127.0.0.1:2376`.
- **`Binding to IP address without --tlsverify is insecure and gives root access on this machine to everyone who has access to your network.`**: the daemon's warning, from its log. Here, "root access" means dev's access: everything dev's account can reach.

```console runnable
$ ss -ltnp | grep ':2376 '
LISTEN 0      4096       127.0.0.1:2376       0.0.0.0:*    users:(("dockerd",pid=16117,fd=5))
```

- **`users:(("dockerd",pid=16117,fd=5))`**: dockerd itself listens, in node1's namespace. The docs' `DOCKERD_ROOTLESS_ROOTLESSKIT_FLAGS` belongs to daemons running without `--detach-netns`, as before Docker Engine 29.5.

### Over SSH

The docs' other way: "To expose the Docker API socket through SSH, you need to make sure `$DOCKER_HOST` is set on the remote host." The client runs `docker system dial-stdio` on the remote host over `ssh`, as dev. dev needs a key; root on node1 copies its `authorized_keys`, which node2's root key opens, as root:

```console runnable
$ mkdir -p /home/dev/.ssh && cp /root/.ssh/authorized_keys /home/dev/.ssh/ && chown -R dev: /home/dev/.ssh && chmod 700 /home/dev/.ssh; grep '^dev:' /etc/shadow | cut -d: -f1,2; ssh -n node2 'ssh -o BatchMode=yes -n dev@node1 id'
dev:!
dev@node1: Permission denied (publickey).
```

- **`dev:!`**: the password field in `/etc/shadow`. BusyBox's `adduser -D` leaves the account locked.
- **`Permission denied (publickey)`**: node1's sshd refuses a locked account, key or not.

`*` means no password, without the lock:

```console runnable
$ sed -i 's/^dev:!:/dev:*:/' /etc/shadow; grep '^dev:' /etc/shadow | cut -d: -f1,2; ssh -n node2 "ssh -o BatchMode=yes -n dev@node1 'id; echo DOCKER_HOST=\$DOCKER_HOST; echo PATH=\$PATH'"
dev:*
uid=1000(dev) gid=1000(dev) groups=1000(dev)
DOCKER_HOST=
PATH=/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin
```

- **`uid=1000(dev)`**: logged in.
- **`DOCKER_HOST=`**: not set, against the docs' advice. **`PATH`** has `/usr/local/bin`, where `docker` is.

From node2, as root:

```console runnable
$ ssh -n node2 docker -H ssh://dev@node1 info -f '{{.SecurityOptions}}'
[name=seccomp,profile=builtin name=rootless name=cgroupns]
```

- **`name=rootless`**: dev's daemon, with no `DOCKER_HOST`. `dial-stdio` runs dev's CLI, which uses dev's current context, `rootless`, the one `install` made. `DOCKER_HOST` matters for setups without that context, as before Docker Engine 23.0.

## Rootless Docker in Docker

The docs' tip for running rootless Docker inside a container of a rootful daemon:

```bash
docker run -d --name dind-rootless --privileged docker:25.0-dind-rootless
```

"The `docker:<version>-dind-rootless` image runs as a non-root user (UID 1000). However, `--privileged` is required for disabling seccomp, AppArmor, and mount masks." The outer daemon is still root: `--privileged` gives the container every capability, and the inner daemon's user is only as safe as that container.

## Published ports

`web` was started with `-p 8081:80`. Who listens on 8081 in node1, as root:

```console runnable
$ ss -ltnp | grep -E ':8081 '; curl -s -o /dev/null -w '%{http_code}\n' http://localhost:8081/
LISTEN 0      4096         0.0.0.0:8081       0.0.0.0:*    users:(("rootlesskit",pid=6443,fd=13))
LISTEN 0      4096            [::]:8081          [::]:*    users:(("rootlesskit",pid=6443,fd=15))
200
```

- **`users:(("rootlesskit",pid=6443,fd=13))`**: RootlessKit's parent, in node1's network namespace, on `0.0.0.0:8081` and `[::]:8081`. Ports from 1024 up need no privilege, so dev may bind them on any host.
- **`200`**: nginx answers through it.

dockerd asked RootlessKit for those two listeners through RootlessKit's API socket. The same API, as dev:

```console runnable
$ curl -s --unix-socket $XDG_RUNTIME_DIR/dockerd-rootless/api.sock http://rootlesskit/v1/info; echo; curl -s --unix-socket $XDG_RUNTIME_DIR/dockerd-rootless/api.sock http://rootlesskit/v1/ports; echo
{"apiVersion":"1.1.2","version":"3.1.0","stateDir":"/home/dev/.docker/run/dockerd-rootless","childPID":6469,"networkDriver":{"driver":"slirp4netns","dns":["10.0.2.3"],"childIP":"10.0.2.100"},"portDriver":{"driver":"builtin","protos":["tcp","tcp4","tcp6","udp","udp4","udp6"]}}
[{"id":1,"spec":{"proto":"tcp4","parentIP":"0.0.0.0","parentPort":8081,"childPort":8081,"childIP":"127.0.0.1"}},{"id":2,"spec":{"proto":"tcp6","parentIP":"::","parentPort":8081,"childPort":8081,"childIP":"::1"}}]
```

- **`/v1/info`**: RootlessKit **`3.1.0`**, the child **`6469`**, the network driver **`slirp4netns`** with its DNS server **`10.0.2.3`** and the namespace's own address **`childIP` `10.0.2.100`**, and the port driver **`builtin`**, which can forward **`tcp`** and **`udp`** only.
- **`/v1/ports`**: one entry per listener. **`"parentIP":"0.0.0.0","parentPort":8081`**: where RootlessKit listens on node1. **`"childIP":"127.0.0.1","childPort":8081`**: where it delivers each connection inside the detached namespace. The IPv6 listener delivers to **`::1`**.

The daemon picked `127.0.0.1` itself. A host address, like `0.0.0.0`, means nothing inside the namespace, so the daemon replaces it with a child address before it reserves the port or writes a rule (from the source, moby `daemon/libnetwork/internal/rlkclient/rootlesskit_client_linux.go`):

```go

// ChildHostIP returns the address that must be used in the child network
// namespace in place of hostIP, a host IP address. In particular, port
// mappings from host IP addresses, and DNAT rules, must use this child
// address in place of the real host address. It may return an invalid
// netip.Addr if the proto and IP family aren't supported.
func (c *PortDriverClient) ChildHostIP(proto string, hostIP netip.Addr) netip.Addr {
	if c == nil {
		return hostIP
	}
	if _, ok := c.protos[c.proto(proto, hostIP)]; !ok {
		// This happens when apiProto="tcp6", portDriverName="slirp4netns",
		// because "slirp4netns" port driver does not support listening on IPv6 yet.
		return netip.Addr{}
	}
	if c.childIP.IsValid() {
		return c.childIP
	}
	// Child namespaces only listen on loopback addresses. Preserve requested
	// loopback addresses (the child namespace's lo covers all of 127.0.0.0/8,
	// and collapsing them makes bindings on the same port but distinct
	// loopback addresses collide); otherwise use the canonical loopback
	// address for the family.
	if hostIP.IsLoopback() {
		return hostIP
	}
	if hostIP.Is6() {
		return netip.IPv6Loopback()
	}
	return netip.MustParseAddr("127.0.0.1")
```

- **`c.protos[c.proto(proto, hostIP)]`**: the port driver's list of protocols from `/v1/info`. A protocol not on it gets no address.
- **`Child namespaces only listen on loopback addresses`**: `0.0.0.0` becomes `127.0.0.1`, an IPv6 address `::1`.

Inside the namespace, two things wait on `127.0.0.1:8081`. The proxies, as root on node1:

```console runnable
$ ps -o pid,args -u dev | grep -E '[d]ocker-proxy' | cut -c1-140
 7498 /usr/local/bin/docker-proxy -proto tcp -host-ip 127.0.0.1 -host-port 8081 -container-ip 172.17.0.2 -container-port 80 -use-listen-fd
 7504 /usr/local/bin/docker-proxy -proto tcp -host-ip ::1 -host-port 8081 -container-ip 172.17.0.2 -container-port 80 -use-listen-fd
```

- **`docker-proxy -proto tcp -host-ip 127.0.0.1 -host-port 8081 -container-ip 172.17.0.2 -container-port 80`**: the userland proxy, one per address family, listening on the child address and running in the detached namespace (it showed there in the namespace listing above).

And a NAT rule, read as dev by entering the child's user and network namespaces:

```console runnable
$ nsenter -U --preserve-credentials -n -t $(cat $XDG_RUNTIME_DIR/dockerd-rootless/child_pid) iptables -t nat -S DOCKER
-N DOCKER
-A DOCKER -d 127.0.0.1/32 ! -i docker0 -p tcp -m tcp --dport 8081 -j DNAT --to-destination 172.17.0.2:80
```

- **`-A DOCKER -d 127.0.0.1/32 ! -i docker0 -p tcp -m tcp --dport 8081 -j DNAT --to-destination 172.17.0.2:80`**: the rule the [[networking]] module showed on a rootful host, with the child address where the host address would be.

### The client's address

Request the page from node2 and read nginx's log, as root on node1:

```console runnable
$ ssh -n node2 curl -s -o /dev/null -w '%{http_code}' http://node1:8081/; echo; su dev -c 'docker logs web 2>/dev/null' | grep 'GET / ' | cut -d' ' -f1-9
200
172.17.0.1 - - [05/Oct/2026:23:10:18 +0000] "GET / HTTP/1.1" 200
172.17.0.1 - - [05/Oct/2026:23:10:18 +0000] "GET / HTTP/1.1" 200
```

- **`172.17.0.1`**, twice: once for the request from node1 above, once for node2's. RootlessKit's connection to `127.0.0.1:8081` reaches `docker-proxy`, which opens a new connection to nginx from the bridge's address. nginx never learns who asked.

The docs: "This is because Docker Engine's `userland-proxy` is incompatible with RootlessKit's source IP propagation." Turn it off in dev's `daemon.json` and restart the daemon. Stopping it first, as dev:

```console runnable
$ kill $(cat $XDG_RUNTIME_DIR/docker.pid); for i in $(seq 30); do pgrep -u dev rootlesskit >/dev/null || break; sleep 1; done; pgrep -u dev -l 'rootlesskit|dockerd|containerd|slirp4netns' || echo 'nothing left'
nothing left
```

- **`kill $(cat $XDG_RUNTIME_DIR/docker.pid)`**: `SIGTERM` to dockerd. When it exits, RootlessKit's child and parent exit too; the loop waits for them.
- **`nothing left`**: no RootlessKit, dockerd, containerd or slirp4netns runs as dev.

Then the new file, and a fresh start:

```console runnable
$ echo '{"registry-mirrors": ["http://mirror:5000"], "userland-proxy": false}' > ~/.config/docker/daemon.json; nohup dockerd-rootless.sh > ~/dockerd.log 2>&1 & for i in $(seq 60); do docker info >/dev/null 2>&1 && break; sleep 1; done; docker start web; docker info 2>/dev/null | grep -A2 'Firewall Backend'
web
 Firewall Backend: iptables
```

- **`"userland-proxy": false`**.
- **`docker start web`**: `web` stopped with the daemon.
- **`Firewall Backend: iptables`**, and nothing under it: `EnableUserlandProxy` and `UserlandProxyPath` are gone from `docker info`.

The same two requests, from node2 and from node1's own address:

```console runnable
$ ssh -n node2 curl -s -o /dev/null -w '%{http_code}' http://node1:8081/; echo; curl -s -o /dev/null -w '%{http_code}\n' http://172.19.0.3:8081/; su dev -c 'docker logs web 2>/dev/null' | grep 'GET / ' | tail -2 | cut -d' ' -f1-9
200
200
172.19.0.4 - - [05/Oct/2026:23:13:52 +0000] "GET / HTTP/1.1" 200
172.19.0.3 - - [05/Oct/2026:23:13:52 +0000] "GET / HTTP/1.1" 200
```

- **`172.19.0.4`**: node2. **`172.19.0.3`**: node1. nginx sees the real clients.

```console runnable
$ pgrep -u dev -l docker-proxy || echo 'no docker-proxy'; nsenter -U --preserve-credentials -n -t $(cat $XDG_RUNTIME_DIR/dockerd-rootless/child_pid) iptables -t nat -S DOCKER
no docker-proxy
-N DOCKER
-A DOCKER -d 127.0.0.1/32 -p tcp -m tcp --dport 8081 -j DNAT --to-destination 172.17.0.2:80
```

- **`no docker-proxy`**.
- **`-A DOCKER -d 127.0.0.1/32 -p tcp -m tcp --dport 8081 -j DNAT --to-destination 172.17.0.2:80`**: no `! -i docker0`: with no proxy to take them, packets from the bridge itself are translated too.

The docs' troubleshooting page adds: "You may also need to load `br_netfilter` kernel module". node1's kernel needed nothing.

### Other network and port drivers

slirp4netns with the `builtin` port driver is one of several pairs. The docs compare them:

| Network driver | Port driver | Net throughput | Port throughput | Source IP propagation | No SUID | Note |
|:--|:--|:--|:--|:--|:--|:--|
| `gvisor-tap-vsock` | `builtin` | Slow | Fast | ✅ (*) | ✅ | Default when slirp4netns is not installed |
| `slirp4netns` | `builtin` | Slow | Fast | ✅ (*) | ✅ | Default when slirp4netns is installed |
| `vpnkit` | `builtin` | Slow | Fast | ✅ (*) | ✅ | Legacy |
| `gvisor-tap-vsock` | `gvisor-tap-vsock` | Slow | Slow | ❌ | ✅ | Not recommended. Use `builtin` port driver instead. |
| `slirp4netns` | `slirp4netns` | Slow | Slow | ✅ | ✅ | |
| `pasta` | `implicit` | Slow | Fast | ✅ | ✅ | Experimental; Needs pasta version 2023_12_04 or later |
| `pasta` | `pesto` | — | — | — | — | IPv4 only; needs Docker Engine 29.8+ |
| `lxc-user-nic` | `builtin` | Fast | Fast | ✅ (*) | ❌ | Experimental |
| `bypass4netns` | `bypass4netns` | Fast | Fast | ✅ | ✅ | Not integrated to RootlessKit as it needs a custom seccomp profile |

"(*) Applicable since RootlessKit v3.0. Also requires `userland-proxy` to be disabled." The **No SUID** column: `lxc-user-nic` needs a privileged helper, configured in `/etc/lxc/lxc-usernet`. "Default when slirp4netns is not installed" holds when `pasta` and `vpnkit` are missing too: the script above tries them first. To pick a pair, set `DOCKERD_ROOTLESS_ROOTLESSKIT_NET` and `DOCKERD_ROOTLESS_ROOTLESSKIT_PORT_DRIVER` in the daemon's environment; with systemd, the docs put them in `~/.config/systemd/user/docker.service.d/override.conf`:

```ini
[Service]
Environment="DOCKERD_ROOTLESS_ROOTLESSKIT_NET=pasta"
Environment="DOCKERD_ROOTLESS_ROOTLESSKIT_PORT_DRIVER=implicit"
```

then `systemctl --user daemon-reload` and `systemctl --user restart docker`.

### Ports below 1024

node1 is itself a container, so Docker set its `ip_unprivileged_port_start` to `0`, and anyone can bind any port. A normal host has `1024`. Set that for a moment, as root:

```console runnable
$ sysctl net.ipv4.ip_unprivileged_port_start; sysctl -w net.ipv4.ip_unprivileged_port_start=1024
net.ipv4.ip_unprivileged_port_start = 0
net.ipv4.ip_unprivileged_port_start = 1024
```

Then, as dev:

```console runnable
$ docker run -d --name web80 -p 80:80 nginx:alpine
740d28181c8f40811a2e8eb14f2b6377837e6a281bedccfcdc89d48766763339
docker: Error response from daemon: failed to set up container networking: driver failed programming external connectivity on endpoint web80 (b0787212d34f30b9333184fc18ae8c208f9bc3ee2b7f4c6828631e8cc5e8b1f0): error while calling RootlessKit PortManager.AddPort(): cannot expose privileged port 80, you can add 'net.ipv4.ip_unprivileged_port_start=80' to /etc/sysctl.conf (currently 1024), or set CAP_NET_BIND_SERVICE on rootlesskit binary, or choose a larger port number (>= 1024): listen tcp4 0.0.0.0:80: bind: permission denied

Run 'docker run --help' for more information
```

- The container ID: the container was created. Only its start failed, and it stays `Created`.
- **`error while calling RootlessKit PortManager.AddPort(): cannot expose privileged port 80`**: dev may not bind 80 in node1's namespace.
- **`you can add 'net.ipv4.ip_unprivileged_port_start=80' to /etc/sysctl.conf (currently 1024)`**: RootlessKit fills in the port you asked for. The docs show an older message, "you might need to add "net.ipv4.ip_unprivileged_port_start=0" (currently 1024)".
- **`or set CAP_NET_BIND_SERVICE on rootlesskit binary`**: the other way. From the docs:

```bash
sudo setcap cap_net_bind_service=ep $(which rootlesskit)
systemctl --user restart docker
```

- **`listen tcp4 0.0.0.0:80: bind: permission denied`**: the kernel's answer to RootlessKit's `listen`.

Put node1 back, as root:

```console runnable
$ sysctl -w net.ipv4.ip_unprivileged_port_start=0; su dev -c 'docker rm -f web80' >/dev/null
net.ipv4.ip_unprivileged_port_start = 0
```

Inside a container, low ports need nothing: Docker sets two sysctls in every container that gets a network namespace of its own (from the source, moby `daemon/oci_linux.go`):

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
```

- **`net.ipv4.ip_unprivileged_port_start`** = `0`: always.
- **`net.ipv4.ping_group_range`** = `0 2147483647`: only when the daemon is **not** in a user namespace: `!userns.RunningInUserNS()`.

On dev's daemon, as dev:

```console runnable
$ docker run --rm alpine:3.22 cat /proc/sys/net/ipv4/ip_unprivileged_port_start /proc/sys/net/ipv4/ping_group_range
0
65534	65534
```

The same on node1's rootful daemon, as root:

```console runnable
$ docker run --rm alpine:3.22 cat /proc/sys/net/ipv4/ip_unprivileged_port_start /proc/sys/net/ipv4/ping_group_range
0
0	2147483647
```

- **`0`** on both.
- **`65534	65534`** against **`0	2147483647`**: dev's daemon is in a user namespace, so it leaves `ping_group_range` alone, and the container's namespace keeps the kernel default. A new network namespace, made as root on node1:

```console runnable
$ unshare -n cat /proc/sys/net/ipv4/ping_group_range
1	0
```

- **`1	0`**: icmp(7): "The default is "1 0", which means no group is allowed to create ICMP Echo sockets." The values are group IDs, read through the reader's user namespace: host GIDs 1 and 0 are not mapped in dev's, so the container shows the overflow ID twice.

### SCTP

As dev:

```console runnable
$ docker run -d --name sctp -p 8082:80/sctp nginx:alpine
f5133c1db97a64c5fe832df4e76c57b5177b35a0f8b379ff310c62326ef52e4e
docker: Error response from daemon: failed to set up container networking: driver failed programming external connectivity on endpoint sctp (309792fa1f890534d6b4c4f64f3a88458a3452de7202023dcedd42f8187f9b98): no IP addresses specified

Run 'docker run --help' for more information
```

- The container is created; the start fails with **`no IP addresses specified`**, a message that does not mention SCTP. The docs list "Exposing SCTP ports" among the features rootless mode does not support.

The path to that message. The port driver's protocols, from `/v1/info` above, are TCP and UDP only, so `ChildHostIP` returns no address for `sctp`, and the NAT port mapper drops every binding with no address (from the source, moby `daemon/libnetwork/portmappers/nat/mapper_linux.go`):

```go
	for i := len(cfg) - 1; i >= 0; i-- {
		var supported bool
		if cfg[i], supported = setChildHostIP(pm.pdc, cfg[i]); !supported {
			cfg = slices.Delete(cfg, i, i+1)
			continue
		}
	}
```

```go
// setChildHostIP returns a modified PortBindingReq that contains the IP
// address that should be used for port allocation, firewall rules, etc. It
// returns false when the PortBindingReq isn't supported by the PortDriverClient.
func setChildHostIP(pdc PortDriverClient, req portmapperapi.PortBindingReq) (portmapperapi.PortBindingReq, bool) {
	if pdc == nil {
		req.ChildHostIP = req.HostIP
		return req, true
	}
	hip, _ := netip.AddrFromSlice(req.HostIP)
	chip := pdc.ChildHostIP(req.Proto.String(), hip.Unmap())
	if !chip.IsValid() {
		return req, false
	}
	req.ChildHostIP = chip.AsSlice()
	return req, true
```

The allocator then gets an empty list of addresses (from the source, moby `daemon/libnetwork/portallocator/portallocator.go`):

```go
	if len(ips) == 0 {
		return 0, errors.New("no IP addresses specified")
	}
```

## Container addresses

`web`'s address, as dev:

```console runnable
$ docker rm -f sctp >/dev/null; docker inspect -f '{{.NetworkSettings.Networks.bridge.IPAddress}}' web
172.17.0.2
```

From node1, as root:

```console runnable
$ ip route get 172.17.0.2; curl -s -m 3 -o /dev/null -w '%{http_code}\n' http://172.17.0.2/; echo exit $?
172.17.0.2 dev docker0 src 172.17.0.1 uid 0
    cache
000
exit 28
```

- **`172.17.0.2 dev docker0 src 172.17.0.1`**: node1 has a `docker0` of its own, the rootful daemon's, on the same subnet. The route leads there.
- **`000`**, **`exit 28`**: curl's timeout. No container has that address on node1's bridge.

The docs: "`IPAddress` shown in `docker inspect` is namespaced inside RootlessKit's network namespace. This means the IP address is not reachable from the host without `nsenter`-ing into the network namespace." The docs' debugging command does that, "`nsenter -U --preserve-credentials -n -m -t $(cat $XDG_RUNTIME_DIR/docker.pid)`". As dev:

```console runnable
$ nsenter -U --preserve-credentials -n -m -t $(cat $XDG_RUNTIME_DIR/docker.pid) ip -br -4 addr
nsenter: reassociate to namespaces failed: Operation not permitted
```

- **`reassociate to namespaces failed: Operation not permitted`**: `docker.pid` is dockerd, and with `--detach-netns`, dockerd's network namespace is node1's. nsenter joins the user namespace first, and from there node1's network namespace is out of reach: the rule from the `RunInNetNS` comment above.

The namespaces to join are the child's:

```console runnable
$ nsenter -U --preserve-credentials -n -m -t $(cat $XDG_RUNTIME_DIR/dockerd-rootless/child_pid) sh -c 'ip -br -4 addr; curl -s -o /dev/null -w "%{http_code}\n" http://172.17.0.2/'
lo               UNKNOWN        127.0.0.1/8
tap0             UP             10.0.2.100/24
docker0          UP             172.17.0.1/16
200
```

- **`tap0`** **`10.0.2.100/24`**: slirp4netns's interface, RootlessKit's `childIP`.
- **`docker0`** **`172.17.0.1/16`**: dev's bridge, `UP`, with `web` on it.
- **`200`**: `web` answers at `172.17.0.2`.

The setup tool has a subcommand for this, `nsenter`:

```console runnable
$ dockerd-rootless-setuptool.sh nsenter ip -br -4 addr
/usr/local/bin/dockerd-rootless-setuptool.sh: unrecognized option: b
/usr/local/bin/dockerd-rootless-setuptool.sh: unrecognized option: r
/usr/local/bin/dockerd-rootless-setuptool.sh: unrecognized option: 4
Usage: /usr/local/bin/dockerd-rootless-setuptool.sh [OPTIONS] COMMAND

A setup tool for Rootless Docker (dockerd-rootless.sh).

Documentation: https://docs.docker.com/go/rootless/

Options:
  -f, --force                Ignore rootful Docker (/var/run/docker.sock)
      --skip-iptables        Ignore missing iptables

Commands:
  check        Check prerequisites
  nsenter      Enter into RootlessKit namespaces (mostly for debugging)
  install      Install systemd unit (if systemd is available) and show how to manage the service
  uninstall    Uninstall systemd unit
```

- **`unrecognized option: b`**, **`r`**, **`4`**: the tool parses its own options with `getopt`, which takes `-br` and `-4` for options of its own. Put `--` before the command.

```console runnable
$ dockerd-rootless-setuptool.sh nsenter -- ip -br -4 addr
lo               UNKNOWN        127.0.0.1/8
eth0@if159       UP             172.19.0.3/16
docker0          DOWN           172.17.0.1/16
```

- **`eth0@if159`** **`172.19.0.3/16`**: node1's own interface, and **`docker0`** `DOWN`: node1's rootful bridge. The tool did not enter the detached namespace. From the source, `dockerd-rootless-setuptool.sh`:

```sh
# CLI subcommand: "nsenter"
cmd_entrypoint_nsenter() {
	# No need to call init()
	pid=$(cat "$XDG_RUNTIME_DIR/dockerd-rootless/child_pid")
	n=""
	# If RootlessKit is running with `--detach-netns` mode, we do NOT enter the detached netns here
	if [ ! -e "$XDG_RUNTIME_DIR/dockerd-rootless/netns" ]; then
		n="-n"
	fi
	exec nsenter --no-fork --wd="$(pwd)" --preserve-credentials -m $n -U -t "$pid" -- "$@"
}
```

- **`if [ ! -e "$XDG_RUNTIME_DIR/dockerd-rootless/netns" ]`**: with `--detach-netns`, the file exists, so no `-n`: the tool enters the child's user and mount namespaces only, and you stay in node1's network. For the containers' network, use `nsenter` with `-n` on `child_pid`, as above.

## The host's network: --net=host

Until Docker Engine 29.5, `--net=host` on a rootless daemon meant RootlessKit's namespace, not the host's. The docs, under "Historical limitations": "Host network (`docker run --net=host`) was namespaced inside RootlessKit. This meant that ports listened by containers with `--net=host` were not reachable from the real host network namespace." With `--detach-netns`, dockerd's own network namespace is the host's, and that is what `--net=host` gives. As dev:

```console runnable
$ docker run -d --name hostweb --net=host nginx:alpine >/dev/null; docker run --rm --net=host alpine:3.22 sh -c 'ip -4 -o addr show eth0; ls /sys; ls /sys/fs'
11: eth0    inet 172.19.0.3/16 brd 172.19.255.255 scope global eth0\       valid_lft forever preferred_lft forever
fs
cgroup
```

- **`hostweb`**: nginx, with `--net=host`.
- **`eth0`** **`172.19.0.3/16`**: node1's own interface, in the second container.
- **`ls /sys`**: **`fs`**, and **`ls /sys/fs`**: **`cgroup`**. Nothing else of `/sys`.

As root on node1, and from node2:

```console runnable
$ ss -ltnp | grep -E ':80 '; ssh -n node2 curl -s -o /dev/null -w '%{http_code}' http://node1/; echo
LISTEN 0      511          0.0.0.0:80         0.0.0.0:*    users:(("nginx",pid=13036,fd=6),("nginx",pid=13035,fd=6),("nginx",pid=13034,fd=6),("nginx",pid=13033,fd=6),("nginx",pid=12990,fd=6))
LISTEN 0      511             [::]:80            [::]:*    users:(("nginx",pid=13036,fd=7),("nginx",pid=13035,fd=7),("nginx",pid=13034,fd=7),("nginx",pid=13033,fd=7),("nginx",pid=12990,fd=7))
200
```

- **`0.0.0.0:80`**, **`[::]:80`**: nginx, in node1's own namespace. No RootlessKit, no proxy. Binding 80 works here only because node1's `ip_unprivileged_port_start` is `0`: container root's `CAP_NET_BIND_SERVICE` belongs to dev's user namespace, which does not own node1's network namespace.
- **`200`** from node2.

```console runnable
$ docker logs hostweb 2>/dev/null | grep 'GET / ' | cut -d' ' -f1-9
172.19.0.4 - - [05/Oct/2026:23:51:38 +0000] "GET / HTTP/1.1" 200
```

- **`172.19.0.4`**: node2's real address, with nothing in between.

The docs suggest it for speed, under "Network is slow": "Use `docker run --net=host` to bypass the user-mode TCP/IP stack. This is applicable since Docker Engine v29.5. However, this requires the container to share the host network namespace, which may not be desirable for security reasons."

Why `/sys` is nearly empty: the daemon removes the `sysfs` mount from a host-network container's spec (from the source, moby `daemon/internal/rootless/specconv/specconv_linux.go`):

```go
	// Fix up /sys if --net=host (with detach-netns)
	detachedNetNS, err := rootless.DetachedNetNS()
	if err != nil {
		return err
	}
	if detachedNetNS != "" {
		netHost, err := isHostNS(spec, specs.NetworkNamespace)
		if err != nil {
			return err
		}
		if netHost {
			// For rootless + host netns, we can't mount sysfs.
			// We can't (non-recursively) bind mount /sys, either.
			//
			// TODO: consider to just rbind /sys from the host with rro,
			// when rro is available (kernel >= 5.12, runc >= 1.1).
			//
			// Relevant: https://github.com/moby/buildkit/blob/v0.12.4/util/rootless/specconv/specconv_linux.go#L15-L34
			// https://github.com/containerd/nerdctl/pull/2723
			if err := removeSysfs(spec); err != nil {
				return err
			}
		}
	}
```

```go
func removeSysfs(s *specs.Spec) error {
	var hasSysfs bool
	for _, mount := range s.Mounts {
		if mount.Type == "sysfs" {
			hasSysfs = true
			break
		}
	}
	if !hasSysfs {
		// NOP, as the user has specified a custom /sys mount
		return nil
	}
	var mounts []specs.Mount // nolint: prealloc
	for _, mount := range s.Mounts {
		if strings.HasPrefix(mount.Destination, "/sys") {
			// Unlike sysfs, mounting cgroup2 does not require the netns to
			// be owned by the userns, so the cgroup mount can be kept when
			// running with cgroup v2. Without it, the container cannot see
			// its own limits (e.g. /sys/fs/cgroup/pids.max), although they
			// are still enforced.
			// https://github.com/moby/moby/issues/44084
			if cgroups.Mode() == cgroups.Unified && path.Clean(mount.Destination) == "/sys/fs/cgroup" {
				mounts = append(mounts, mount)
			}
			continue
		}
		mounts = append(mounts, mount)
	}
	s.Mounts = mounts
	return nil
```

- **`For rootless + host netns, we can't mount sysfs.`**: mounting `sysfs` requires the network namespace to be owned by the container's user namespace, as the second comment says. node1's belongs to the initial user namespace.
- **`if strings.HasPrefix(mount.Destination, "/sys")`**: every mount under `/sys` goes, except **`/sys/fs/cgroup`** on cgroup v2, which has no such requirement, so the container can still read its limits.

A container on dev's bridge, for comparison:

```console runnable
$ docker rm -f hostweb >/dev/null; docker run --rm alpine:3.22 ls /sys
block
bus
class
dev
devices
firmware
fs
kernel
module
```

## Ping

As dev:

```console runnable
$ docker run --rm alpine:3.22 ping -c 1 -W 2 172.19.0.4 | grep -E 'bytes from|packets'
64 bytes from 172.19.0.4: seq=0 ttl=254 time=0.592 ms
1 packets transmitted, 1 packets received, 0% packet loss
```

- **`64 bytes from 172.19.0.4`**: ping works from a container. The container's ping uses its own namespace; slirp4netns sends the echo on from node1, as dev.

The docs, under "Routing ping packets": "On some distributions, `ping` does not work by default." Make node1 one of them, as root, and try again, then put it back:

```console runnable
$ sysctl -w net.ipv4.ping_group_range='1 0'; su dev -c 'docker run --rm alpine:3.22 ping -c 1 -W 2 172.19.0.4' | grep -E 'bytes from|packets'; sysctl -w net.ipv4.ping_group_range='0 2147483647'
net.ipv4.ping_group_range = 1 0
1 packets transmitted, 0 packets received, 100% packet loss
net.ipv4.ping_group_range = 0 2147483647
```

- **`net.ipv4.ping_group_range = 1 0`**: no group may create ICMP Echo sockets in node1's namespace, dev's included.
- **`100% packet loss`**: the container's own setting did not change; node1's did.
- The fix the docs give: "Add `net.ipv4.ping_group_range = 0   2147483647` to `/etc/sysctl.conf` (or `/etc/sysctl.d`) and run `sudo sysctl --system` to allow using `ping`."

## Resource limits

`docker info` above said `Cgroup Driver: none`. The docs: "Limiting resources with cgroup-related `docker run` flags such as `--cpus`, `--memory`, `--pids-limit` is supported only when running with cgroup v2 and systemd." and "When these conditions are not satisfied, rootless mode ignores the cgroup-related `docker run` flags." node1 has cgroup v2 and no systemd. As dev:

```console runnable
$ docker run --rm --memory 64m --cpus 0.5 --pids-limit 20 alpine:3.22 sh -c 'cat /proc/self/cgroup; cat /sys/fs/cgroup/memory.max /sys/fs/cgroup/pids.max'
0::/
max
max
```

- No error and no warning.
- **`0::/`**: the container's cgroup, as its own cgroup namespace shows it: the root, no cgroup of its own.
- **`max`**, **`max`**: no memory limit, no process limit.

The daemon wipes the settings from the container's spec before runc sees them (from the source, moby `daemon/internal/rootless/specconv/specconv_linux.go`):

```go
func toRootless(spec *specs.Spec, v2Controllers []string, currentOOMScoreAdj int) error {
	if len(v2Controllers) == 0 {
		if spec.Linux != nil {
			// Remove cgroup settings.
			spec.Linux.Resources = nil
			spec.Linux.CgroupsPath = ""
		}
```

- **`v2Controllers`**: the controllers systemd gives the user. Without systemd, none, so **`Resources = nil`**: every limit, and **`CgroupsPath = ""`**: no cgroup.

What Docker still says about it:

```console runnable
$ docker run -d --name limited --memory 64m alpine:3.22 sleep 300; docker inspect -f '{{.HostConfig.Memory}} {{.HostConfig.NanoCpus}}' limited; docker stats --no-stream --format '{{.Name}} {{.MemUsage}} {{.CPUPerc}}' limited
4d50484ecbada7c1de655b992270adb2583d2d4157cb54880b08816569e4afe6
67108864 0
limited 423.5MiB / 1.926GiB 0.67%
```

- **`67108864 0`**: `docker inspect` keeps the 64 MiB as asked. `NanoCpus` is `0` because this run set no `--cpus`.
- **`423.5MiB / 1.926GiB`**: not the container's numbers.

Where the processes really are, as dev, and node1's own cgroup, as root:

```console runnable
$ docker run -d --name limited --memory 64m alpine:3.22 sleep 300 >/dev/null; cat /proc/$(docker inspect -f '{{.State.Pid}}' limited)/cgroup; docker stats --no-stream --format '{{.MemUsage}}' limited
0::/init
423.6MiB / 1.926GiB
```

```console runnable
$ echo $(( ($(cat /sys/fs/cgroup/memory.current) - $(awk '/^inactive_file /{print $2}' /sys/fs/cgroup/memory.stat)) / 1048576 ))MiB; cat /sys/fs/cgroup/memory.max; grep MemTotal /proc/meminfo
417MiB
2147483648
MemTotal:        2019912 kB
```

- **`0::/init`**: from node1's view, the container's `sleep` is in node1's own cgroup `/init`, with the daemon and everything else on node1.
- **`423.6MiB`** against **`417MiB`**: `docker stats` reports about what all of node1 uses (node1's `memory.current` minus `inactive_file`, the way `docker stats` counts).
- **`1.926GiB`**: node1's `MemTotal`, 2019912 kB, not node1's `memory.max` (`2147483648`, 2 GiB) and not 64 MiB.

`docker top` failed earlier for the same reason, and so does `docker update`:

```console runnable
$ docker update --memory 128m limited; docker rm -f limited >/dev/null
Error response from daemon: Cannot update container 4d50484ecbada7c1de655b992270adb2583d2d4157cb54880b08816569e4afe6: runc did not terminate successfully: exit status 1: openat2 /sys/fs/cgroup/4d50484ecbada7c1de655b992270adb2583d2d4157cb54880b08816569e4afe6/memory.max: no such file or directory
```

- **`openat2 /sys/fs/cgroup/4d50484e…/memory.max: no such file or directory`**: runc looks for the cgroup that was never made.

With systemd and cgroup v2, `docker info` shows `Cgroup Driver: systemd` and the flags work, for the controllers systemd delegates to the user. The docs: "typically, only `memory` and `pids` controllers are delegated to non-root users by default." They are listed in the user's cgroup:

```bash
cat /sys/fs/cgroup/user.slice/user-$(id -u).slice/user@$(id -u).service/cgroup.controllers
# memory pids
```

For the others, root delegates them all, in `/etc/systemd/system/user@.service.d/delegate.conf`, and runs `sudo systemctl daemon-reload`:

```ini
[Service]
Delegate=cpu cpuset io memory pids
```

"Delegating `cpuset` requires systemd 244 or later."

```quiz
id: memory-limit
question: "On a rootless daemon whose `docker info` shows `Cgroup Driver: none`, you run `docker run -d --memory 64m app`. What happens?"
options:
  - text: "The run fails: rootless mode has no memory limits"
    why: "Nothing fails and nothing warns. The flag is dropped from the container's spec."
  - text: "The container starts with no memory limit, and `docker inspect` still shows 64 MiB"
    correct: true
  - text: "RootlessKit enforces the limit instead of cgroups"
    why: RootlessKit does not limit memory; without cgroups, nothing does.
  - text: "The limit applies to the whole rootless daemon"
    why: "No cgroup is made at all. The container shares whatever cgroup the daemon runs in."
explain: "Without cgroup v2 and systemd, the daemon sets the spec's `Resources` to nil. `HostConfig.Memory` keeps 64 MiB, `memory.max` stays `max`, and `docker update` fails because the container has no cgroup."
```

### Limits without cgroups

The docs offer per-process limits instead: "`ulimit` and `cpulimit`, though they work in process-granularity rather than in container-granularity, and can be arbitrarily disabled by the container process." For memory, "To limit max VSZ to 64MiB (similar to `docker run --memory 64m`)", as dev:

```console runnable
$ docker run --rm alpine:3.22 sh -c 'ulimit -v 65536; dd if=/dev/zero of=/dev/null bs=100M count=1'
dd: out of memory
```

- **`ulimit -v 65536`**: the shell and its children may map at most 65536 KiB of virtual memory.
- **`dd: out of memory`**: `bs=100M` asks for a 100 MiB buffer. A limit on address space, not on memory used: a program that maps more than it touches fails too.

For processes, "To limit max number of processes to 100 per namespaced UID 2000 (similar to `docker run --pids-limit=100`): `docker run --user 2000 --ulimit nproc=100 <IMAGE> <COMMAND>`". The `--user` matters. As dev:

```console runnable
$ ps -L -u dev --no-headers | wc -l
69
```

```console runnable
$ docker run --rm --ulimit nproc=3 alpine:3.22 sh -c 'sleep 1 & wait; echo forked'
sh: can't fork: Resource temporarily unavailable
```

- **`69`**: threads of dev's processes: RootlessKit, slirp4netns, dockerd, containerd, the shims, and the containers' root processes, such as `web`'s nginx master.
- **`sh: can't fork: Resource temporarily unavailable`**: with `nproc=3`, as container root. getrlimit(2): "This is a limit on the number of extant process (or, more precisely on Linux, threads) for the real user ID of the calling process. So long as the current number of processes belonging to this process's real user ID is greater than or equal to this limit, fork(2) fails with the error EAGAIN." Container root's real user ID is dev, with 69.

The same man page: "The RLIMIT_NPROC limit is not enforced for processes that have either the CAP_SYS_ADMIN or the CAP_SYS_RESOURCE capability, or run with real user ID 0." That means the host's UID 0; container root here is dev.

With `--user 2000`, which is host UID 101999 and runs nothing else:

```console runnable
$ docker run --rm --user 2000 --ulimit nproc=10 alpine:3.22 sh -c 'for i in $(seq 12); do sleep 2 & echo "sleep $i started"; done; wait' 2>&1 | tail -3
sleep 8 started
sleep 9 started
sh: can't fork: Resource temporarily unavailable
```

- **`sleep 9 started`**, then **`can't fork`**: the shell and nine `sleep`s make ten processes for UID 2000, and the eleventh fork fails.

The limit needs some room at the start, too:

```console runnable
$ docker run --rm --user 2000 --ulimit nproc=4 alpine:3.22 true; docker run --rm --user 2000 --ulimit nproc=6 alpine:3.22 true && echo started
exec /bin/true: resource temporarily unavailable
started
```

- **`exec /bin/true: resource temporarily unavailable`** with `nproc=4`, and **`started`** with `nproc=6`. runc's own process switches to UID 2000 before it runs the command, and its threads already count against the limit at that moment. execve(2): "EAGAIN (since Linux 3.1) Having changed its real UID using one of the set*uid() calls, the caller was—and is now still—above its RLIMIT_NPROC resource limit (see setrlimit(2))."

```console runnable
$ docker run --rm --user 2000 --ulimit nproc=3 alpine:3.22 sh -c 'for i in 1 2 3; do sleep 2 & done; wait'
exec /bin/sh: resource temporarily unavailable
```

- **`exec /bin/sh: resource temporarily unavailable`**: `nproc=3`, the same failure.

The limit is per host UID: every container of dev's that runs as UID 2000 shares the same count.

## What does not work

The docs list four features rootless mode does not support: "AppArmor", "Checkpoint", "Overlay network" and "Exposing SCTP ports". SCTP failed above. An overlay network needs a swarm; `docker swarm init` itself works, as dev:

```console runnable
$ timeout 60 docker swarm init 2>&1 | head -2; docker network create -d overlay ov; docker service create -d --name s --network ov nginx:alpine; sleep 15; docker service ps s --no-trunc --format '{{.CurrentState}} | {{.Error}}' | head -3
Swarm initialized: current node (oohzwa6r81hfndu4dllhtregi) is now a manager.

wksfslg4yuybwg4k558y0pj71
yc1nk1jem8jav5xt4b33rxqkd
Rejected 4 seconds ago | "mkdir /var/lib/docker/network: permission denied"
Rejected 9 seconds ago | "mkdir /var/lib/docker/network: permission denied"
Rejected 14 seconds ago | "mkdir /var/lib/docker/network: permission denied"
```

- **`Swarm initialized: current node (…) is now a manager.`**, and the network and service IDs: accepted. (The rest of the `init` output, with the join token, is cut by `head -2`.)
- **`Rejected`** … **`"mkdir /var/lib/docker/network: permission denied"`**: every task fails. The path is node1's rootful data root, not dev's `~/.local/share/docker`, and dev may not write there.

```console runnable
$ docker service rm s >/dev/null; docker network rm ov >/dev/null; docker swarm leave --force
Node left the swarm.
```

AppArmor needs a host with AppArmor; node1 has none, and dev's `docker info` above lists no `apparmor` under `Security Options`.

## Stop and uninstall

As dev, removing `web` and stopping the daemon:

```console runnable
$ docker rm -f web >/dev/null; kill $(cat $XDG_RUNTIME_DIR/docker.pid); for i in $(seq 30); do pgrep -u dev rootlesskit >/dev/null || break; sleep 1; done; dockerd-rootless-setuptool.sh uninstall
[ERROR] Missing system requirements. Run the following commands to
[ERROR] install the requirements and run this tool again.
[ERROR] Alternatively iptables checks can be disabled with --skip-iptables .

########## BEGIN ##########
sudo sh -eux <<EOF
# Load nf_tables module
modprobe nf_tables
EOF
########## END ##########
```

- **`kill $(cat $XDG_RUNTIME_DIR/docker.pid)`**: stops the daemon. With systemd, `systemctl --user stop docker`.
- **`uninstall`**: refuses, for the same false `nf_tables` alarm as `check`. `uninstall` checks the host first. Its context is still there:

```console runnable
$ docker context ls; docker ps 2>&1 | head -2
NAME         DESCRIPTION                               DOCKER ENDPOINT                            ERROR
default      Current DOCKER_HOST based configuration   unix:///var/run/docker.sock
rootless *   Rootless mode                             unix:///home/dev/.docker/run/docker.sock
failed to connect to the docker API at unix:///home/dev/.docker/run/docker.sock; check if the path is correct and if the daemon is running: dial unix /home/dev/.docker/run/docker.sock: connect: no such file or directory
```

- **`rootless *`**: still current.
- **`failed to connect to the docker API at unix:///home/dev/.docker/run/docker.sock`** … **`connect: no such file or directory`**: the daemon removed its socket when it stopped.

Data in a volume makes the last step harder. On a fresh daemon, a container leaves files owned by a container user, as dev:

```console runnable
$ docker run --rm -v data:/data alpine:3.22 sh -c 'mkdir /data/app && touch /data/app/db && chown -R 1000:1000 /data/app'; ls -ln ~/.local/share/docker/volumes/data/_data ~/.local/share/docker/volumes/data/_data/app
/home/dev/.local/share/docker/volumes/data/_data:
total 0
drwxr-xr-x    2 100999   100999          60 Oct  5 23:14 app

/home/dev/.local/share/docker/volumes/data/_data/app:
total 0
-rw-r--r--    1 100999   100999           0 Oct  5 23:14 db
```

- **`100999   100999`**: container UID 1000, as in the bind mount above.

Stop it, and uninstall with `--skip-iptables`:

```console runnable
$ kill $(cat $XDG_RUNTIME_DIR/docker.pid); for i in $(seq 30); do pgrep -u dev rootlesskit >/dev/null || break; sleep 1; done; dockerd-rootless-setuptool.sh uninstall --skip-iptables
[INFO] systemd not detected, dockerd-rootless.sh needs to be stopped manually:
[INFO] Deleted CLI context "rootless"
Current context is now "default"
[INFO] Configured CLI to use the "default" context.
[INFO]
[INFO] Make sure to unset or update the environment PATH, DOCKER_HOST, and DOCKER_CONTEXT environment variables if you have added them to `~/.bashrc`.
[INFO] This uninstallation tool does NOT remove Docker binaries and data.
[INFO] To remove data, run: `/usr/local/bin/rootlesskit rm -rf /home/dev/.local/share/docker`
```

- **`systemd not detected, dockerd-rootless.sh needs to be stopped manually:`**: on a systemd host, the tool stops and disables the unit and deletes its file. Here it can only remind you.
- **`Deleted CLI context "rootless"`**, **`Current context is now "default"`**.
- **`This uninstallation tool does NOT remove Docker binaries and data.`**
- **`To remove data, run: `/usr/local/bin/rootlesskit rm -rf /home/dev/.local/share/docker``**.

From the source:

```sh
cmd_entrypoint_uninstall() {
	init
	# requirements are already checked in init()
	if [ -z "$SYSTEMD" ]; then
		INFO "systemd not detected, ${DOCKERD_ROOTLESS_SH} needs to be stopped manually:"
	else
		unit_file="${CFG_DIR}/systemd/user/${SYSTEMD_UNIT}"
		(
			set -x
			systemctl --user stop "${SYSTEMD_UNIT}"
		) || :
		(
			set -x
			systemctl --user disable "${SYSTEMD_UNIT}"
		) || :
		rm -f "${unit_file}"
		INFO "Uninstalled ${SYSTEMD_UNIT}"
	fi

	if cli_ctx_exists "${CLI_CONTEXT}"; then
		cli_ctx_rm "${CLI_CONTEXT}"
		INFO "Deleted CLI context \"${CLI_CONTEXT}\""
	fi
	unset DOCKER_HOST
	unset DOCKER_CONTEXT
	cli_ctx_use "default"
	INFO 'Configured CLI to use the "default" context.'
	INFO
	INFO 'Make sure to unset or update the environment PATH, DOCKER_HOST, and DOCKER_CONTEXT environment variables if you have added them to `~/.bashrc`.'
	INFO "This uninstallation tool does NOT remove Docker binaries and data."
	INFO "To remove data, run: \`$BIN/rootlesskit rm -rf $HOME/.local/share/docker\`"
```

```console runnable
$ docker context ls; cat ~/.docker/config.json
NAME        DESCRIPTION                               DOCKER ENDPOINT               ERROR
default *   Current DOCKER_HOST based configuration   unix:///var/run/docker.sock
{
	"auths": {}
}
```

- **`default *`**: the only context.
- **`"auths": {}`**: `config.json` no longer names a current context.

Now the data, as dev, the plain way:

```console runnable
$ rm -rf ~/.local/share/docker
rm: can't remove '/home/dev/.local/share/docker/volumes/data/_data/app/db': Permission denied
```

- **`can't remove '/home/dev/.local/share/docker/volumes/data/_data/app/db': Permission denied`**: the file belongs to 100999. dev cannot delete it, and cannot delete its directory, `app`, also 100999's.

The way the tool said:

```console runnable
$ rootlesskit rm -rf ~/.local/share/docker; ls -A ~/.local/share; echo exit $?
exit 0
```

- **`rootlesskit rm -rf`**: RootlessKit runs `rm` as root of a new user namespace with dev's mapping, where 100999 is UID 1000 and root may delete it.
- `ls -A` prints nothing, and exits `0`: `~/.local/share` is empty. dev's ranges in `/etc/subuid` and `/etc/subgid` stay until root removes them.

## When it goes wrong

The docs' troubleshooting page, error by error, with the cause each one names:

| Error | Cause and fix |
|:--|:--|
| `[rootlesskit:parent] error: failed to start the child: fork/exec /proc/self/exe: operation not permitted` | "mostly when the value of `/proc/sys/kernel/unprivileged_userns_clone` is set to 0": set `kernel.unprivileged_userns_clone=1` |
| `[rootlesskit:parent] error: failed to start the child: fork/exec /proc/self/exe: no space left on device` | "mostly when the value of `/proc/sys/user/max_user_namespaces` is too small": set `user.max_user_namespaces=28633` |
| `failed to setup UID/GID map: failed to compute uid/gid map: No subuid ranges found for user 1001 ("testuser")` | no lines in `/etc/subuid` and `/etc/subgid` |
| `could not get XDG_RUNTIME_DIR` | `XDG_RUNTIME_DIR` is not set |
| `systemctl --user` fails with `Failed to connect to bus: No such file or directory` | "mostly when you switch from the root user to a non-root user with `sudo`": log in through `pam_systemd`, with `ssh <USERNAME>@localhost` or `machinectl shell <USERNAME>@` |
| The daemon does not start at boot | `sudo loginctl enable-linger $(whoami)` |
| `failed to register layer: Error processing tar file(exit status 1): lchown <FILE>: invalid argument` | too few IDs in `/etc/subuid` or `/etc/subgid` for the image's files: "65,536 entries are sufficient for most images" |
| `failed to register layer: ApplyLayer exit status 1 stdout:  stderr: lchown <FILE>: operation not permitted` | "mostly when `~/.local/share/docker` is located on NFS": set a `data-root` that is not |
| `OCI runtime create failed: …: read unix @->/run/systemd/private: read: connection reset by peer: unknown.` | "on cgroup v2 hosts mostly when the dbus daemon is not running for the user": install `dbus-user-session` (or `dbus-daemon`) and log in again |

```quiz
id: reach-container
question: "dev's container `web` has the address 172.17.0.2 on a rootless daemon started by `dockerd-rootless.sh` with its defaults. Which command, run as dev, gets nginx's page from that address?"
options:
  - text: "`curl http://172.17.0.2/`"
    why: "The address is inside RootlessKit's detached namespace. On the host, the route leads to the host's own `docker0`, if it has one, and the request times out."
  - text: "`nsenter -U --preserve-credentials -n -m -t $(cat $XDG_RUNTIME_DIR/docker.pid) curl http://172.17.0.2/`"
    why: "The docs' debugging command. With `--detach-netns`, dockerd runs in the host's network namespace, and joining it from dev's user namespace fails with `Operation not permitted`."
  - text: "`nsenter -U --preserve-credentials -n -m -t $(cat $XDG_RUNTIME_DIR/dockerd-rootless/child_pid) curl http://172.17.0.2/`"
    correct: true
  - text: "`dockerd-rootless-setuptool.sh nsenter -- curl http://172.17.0.2/`"
    why: "With `--detach-netns`, the tool joins only the user and mount namespaces and leaves you in the host's network."
explain: "The containers' network is the detached namespace of RootlessKit's child, whose PID is in `child_pid`. Joining the child's user namespace first gives dev the right to join its network namespace."
```

```quiz
id: client-address
question: "nginx runs on a rootless daemon with `-p 8081:80`, and dev's `daemon.json` sets only a registry mirror. A client at 192.168.1.50 requests the page. Which address does nginx log?"
options:
  - text: "192.168.1.50"
    why: "Only with `\"userland-proxy\": false`. Then a DNAT rule takes the connection, and RootlessKit's builtin port driver keeps the client's address."
  - text: "10.0.2.100"
    why: "That is the namespace's address on `tap0`, for traffic going out through slirp4netns."
  - text: "172.17.0.1"
    correct: true
  - text: "127.0.0.1"
    why: "RootlessKit delivers to 127.0.0.1:8081, but docker-proxy listens there and opens a new connection to nginx."
explain: "RootlessKit hands each connection to 127.0.0.1:8081 in the detached namespace. With the userland proxy on, docker-proxy takes it and connects to nginx from the bridge's address."
```

```command
id: rootless-context
question: "Create a CLI context called `rootless` for the daemon listening on `unix:///home/dev/.docker/run/docker.sock`."
accept:
  - docker context create rootless --docker host=unix:///home/dev/.docker/run/docker.sock
  - docker context create rootless --docker "host=unix:///home/dev/.docker/run/docker.sock"
pattern: '^docker context create rootless --docker ["'']?host=unix:///home/dev/\.docker/run/docker\.sock["'']?$'
```

```mistakes
- **Running the setup tool or `dockerd-rootless.sh` as root, or with `sudo`.** They run as the user. The tool refuses root, and refuses a user who can write `/var/run/docker.sock`, as a member of the `docker` group can, unless you add `--force`.
- **Starting `dockerd-rootless.sh` without `XDG_RUNTIME_DIR`.** A shell from `su` or `sudo` has none. On a host without systemd, export the directory `install` printed.
- **Editing `/etc/docker/daemon.json` for a rootless daemon.** It reads `~/.config/docker/daemon.json`.
- **Becoming the user with `su` or `sudo` on a systemd host.** `systemctl --user` needs a login through `pam_systemd`: `ssh`, or `machinectl shell dev@`.
- **Trusting `--memory`, `--cpus` and `--pids-limit` without checking `Cgroup Driver`.** With `none`, they are dropped without a warning, and `docker inspect` still shows them.
- **`--ulimit nproc` with no `--user`.** Container root is the user who runs the daemon, whose own processes already count.
- **Running the check's `modprobe` line in the sandbox.** The sandbox shares its kernel with the machine Docker runs on.
- **Reaching for a container's IP address from the host.** It is inside RootlessKit's namespace: publish a port, or `nsenter` into `child_pid`'s namespaces, not `docker.pid`'s.
- **Expecting client addresses behind `-p` with the userland proxy on.** Every request comes from the bridge. Set `"userland-proxy": false`.
- **Adding RootlessKit's `-p` for the daemon's own TCP socket.** With `--detach-netns`, dockerd listens on the host itself, and the two collide: `address already in use`. `-H tcp://` alone is enough, with TLS.
- **Logging in over SSH as a user whose account is locked.** sshd refuses `!` in `/etc/shadow` even with a valid key.
- **Deleting the data directory with plain `rm -rf`.** Files owned by container users belong to subordinate IDs. Use `rootlesskit rm -rf ~/.local/share/docker`.
```

## Practice

```task
id: rootless-dev
title: A rootless daemon for dev
goal: |
  Set up rootless Docker for a new user on node 1, with Docker's setup tool:

  - a user `dev`, with the subordinate UID and GID range `100000:65536`
  - `dev`'s own daemon, running as `dev`, pulling through `http://mirror:5000`
  - `dev`'s CLI using the context `rootless` that the setup tool creates
  - on that daemon, a container `web` from `nginx:alpine`, published on port 8081

  The node's own daemon must not run `web`. node1 has no systemd, and its iptables check fails falsely: give the tool `--skip-iptables`.
hints:
  - "As root: `adduser -D dev`, and a line `dev:100000:65536` in both `/etc/subuid` and `/etc/subgid`."
  - "As dev, after `su - dev`: `dockerd-rootless-setuptool.sh install --skip-iptables`, then write `~/.config/docker/daemon.json`."
  - "Still as dev: `export XDG_RUNTIME_DIR=$HOME/.docker/run`, then `nohup dockerd-rootless.sh > ~/dockerd.log 2>&1 &`, and wait until `docker info` answers."
setup: |
  if id dev >/dev/null 2>&1; then
    pkill -u dev; sleep 2; pkill -9 -u dev
    ps -eo pid=,uid= | awk '$2 >= 100000 && $2 < 165536 {print $1}' | xargs -r kill -9
    deluser --remove-home dev 2>/dev/null; delgroup dev 2>/dev/null
  fi
  sed -i '/^dev:/d' /etc/subuid /etc/subgid
  true
checks:
  - name: dev's daemon runs as dev, in rootless mode
    run: |
      pgrep -u dev -x dockerd >/dev/null && su dev -c "docker info -f '{{json .SecurityOptions}}'" | grep -o name=rootless
    expect: name=rootless
  - name: It pulls through the mirror
    run: |
      su dev -c "docker info -f '{{.RegistryConfig.Mirrors}}'"
    expect: "[http://mirror:5000/]"
  - name: dev's CLI uses the context rootless, at dev's socket
    run: |
      su dev -c "docker context show; docker context inspect -f '{{.Endpoints.docker.Host}}' rootless"
    expect: |-
      rootless
      unix:///home/dev/.docker/run/docker.sock
  - name: web runs on dev's daemon, not the node's, and answers on 8081
    run: |
      su dev -c "docker inspect -f '{{.State.Running}} {{.Config.Image}}' web" && docker ps -aq -f name=^web$ | wc -l && curl -s localhost:8081 | grep -o 'Welcome to nginx!' | head -1
    expect: |-
      true nginx:alpine
      0
      Welcome to nginx!
  - name: On the host, nginx runs as dev and its workers as 100100
    run: ps -eo user=,comm= | awk '$2 == "nginx" {print $1}' | sort -u | paste -sd' '
    expect: 100100 dev
solution: |
  adduser -D dev
  echo dev:100000:65536 >> /etc/subuid
  echo dev:100000:65536 >> /etc/subgid
  su - dev
  dockerd-rootless-setuptool.sh install --skip-iptables
  mkdir -p ~/.config/docker
  echo '{"registry-mirrors": ["http://mirror:5000"]}' > ~/.config/docker/daemon.json
  export XDG_RUNTIME_DIR=$HOME/.docker/run
  nohup dockerd-rootless.sh > ~/dockerd.log 2>&1 &
  until docker info >/dev/null 2>&1; do sleep 1; done
  docker run -d --name web -p 8081:80 nginx:alpine
  exit
```

```exercise
id: rootless-config
title: Where dev's daemon keeps its data
prompt: |
  Write `dev`'s rootless `daemon.json` so that its daemon:

  - keeps its data in `/home/dev/docker-data` instead of `~/.local/share/docker`
  - lets apps behind its published ports see the real client address
  - still pulls through `http://mirror:5000`

  The checker creates `dev` if needed, restarts `dev`'s daemon with your file (its socket is `/home/dev/.docker/run/docker.sock`), then runs nginx on port 8089 and requests it through the node's own address. A data root must be on a filesystem overlayfs can use: in the sandbox, keep it under `/home`.
file: /home/dev/.config/docker/daemon.json
lang: json
starter: |
  {
    "registry-mirrors": ["http://mirror:5000"]
  }
lint:
  - name: Sets data-root
    match: '"data-root"\s*:'
  - name: Turns the userland proxy off
    match: '"userland-proxy"\s*:\s*false'
before: |
  id dev >/dev/null 2>&1 || adduser -D dev
  grep -q '^dev:' /etc/subuid || echo dev:100000:65536 >> /etc/subuid
  grep -q '^dev:' /etc/subgid || echo dev:100000:65536 >> /etc/subgid
  install -d -m 700 -o dev -g dev /home/dev/.docker /home/dev/.docker/run
  chown -R dev:dev /home/dev/.config
  pkill -u dev; for i in $(seq 1 20); do pgrep -u dev >/dev/null || break; sleep 1; done; pkill -9 -u dev
  su dev -c 'cd; export XDG_RUNTIME_DIR=$HOME/.docker/run; nohup dockerd-rootless.sh > ~/dockerd.log 2>&1 &'
  for i in $(seq 1 30); do docker -H unix:///home/dev/.docker/run/docker.sock info >/dev/null 2>&1 && break; sleep 1; done
checks:
  - name: dev's daemon keeps its data in /home/dev/docker-data and uses the mirror
    run: docker -H unix:///home/dev/.docker/run/docker.sock info -f '{{.DockerRootDir}} {{.RegistryConfig.Mirrors}}'
    expect: /home/dev/docker-data [http://mirror:5000/]
  - name: nginx behind a published port logs the node's own address
    run: |
      H=unix:///home/dev/.docker/run/docker.sock
      docker -H $H rm -f probe >/dev/null 2>&1
      docker -H $H run -d --name probe -p 8089:80 nginx:alpine >/dev/null
      a=$(ip -o -4 addr show eth0 | awk '{print $4}' | cut -d/ -f1)
      for i in $(seq 1 20); do curl -s "http://$a:8089" >/dev/null && break; sleep 1; done
      docker -H $H logs probe 2>/dev/null | grep -c "^$a "
    expect: "1"
solution: |
  {
    "registry-mirrors": ["http://mirror:5000"],
    "data-root": "/home/dev/docker-data",
    "userland-proxy": false
  }
```
