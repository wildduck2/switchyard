---
id: devices-gpus-and-ulimits
title: Devices, GPUs, and ulimits
summary: "A FUSE filesystem needs /dev/fuse, a model needs a GPU, a database needs more open files than the default allows. Read a container's device rules in its OCI spec, give it exactly the device it needs instead of `--privileged`, describe devices with a CDI spec and see how `--gpus` turns into CDI names, set per-process limits and the daemon's defaults, throttle disk I/O, and learn which settings `docker update` can change on a running container."
minutes: 39
objectives:
  - Read a container's device cgroup rules in its OCI spec, and explain why a bind-mounted or `mknod`-created node is refused
  - Give a container one host device or a directory of devices with `--device` and the permissions it needs, or a `--device-cgroup-rule` for devices that come later, instead of `--privileged`
  - Write a CDI spec, request its devices with `--device vendor/class=name`, and know what the container stores and when the spec is read
  - Request GPUs with `--gpus`, read the device request it stores, and follow how the daemon turns it into CDI device names
  - Set ulimits per container and as the daemon's default, and know when each applies and why `nproc` is shared by a user ID
  - Throttle a container's disk I/O, and know what `docker update` changes on a running container and what needs a new one
sources:
  - title: "docker container run: --device"
    url: https://docs.docker.com/reference/cli/docker/container/run/#device
  - title: "Resource constraints: GPU"
    url: https://docs.docker.com/engine/containers/resource_constraints/#gpu
  - title: "dockerd: CDI devices"
    url: https://docs.docker.com/reference/cli/dockerd/#configure-cdi-devices
  - title: "docker container run: --ulimit"
    url: https://docs.docker.com/reference/cli/docker/container/run/#ulimit
  - title: docker container update
    url: https://docs.docker.com/reference/cli/docker/container/update/
resources:
  - title: Container Device Interface specification
    url: https://github.com/cncf-tags/container-device-interface/blob/main/SPEC.md
    kind: spec
    note: "Every field a CDI spec file may have: device nodes, mounts, environment, hooks."
  - title: "moby: daemon/devices_amd_linux.go"
    url: https://github.com/moby/moby/blob/docker-v29.8.1/daemon/devices_amd_linux.go
    kind: reference
    note: "Where --gpus becomes a CDI request when no NVIDIA tools are installed."
  - title: NVIDIA Container Toolkit
    url: https://docs.nvidia.com/datacenter/cloud-native/container-toolkit/latest/install-guide.html
    kind: docs
    note: "What a host needs before --gpus works, and how nvidia-ctk writes a CDI spec for its GPUs."
  - title: "Control Group v2: device controller"
    url: https://docs.kernel.org/admin-guide/cgroup-v2.html#device-controller
    kind: reference
    note: "How the kernel decides which device nodes a cgroup may open."
  - title: "getrlimit(2)"
    url: https://man7.org/linux/man-pages/man2/getrlimit.2.html
    kind: reference
    note: "Every ulimit, and what RLIMIT_NPROC really counts."
---

## Devices are files, and a rule

A device is a special file in `/dev` with a type, `c` for character or `b` for block, and two numbers, **major** and **minor**, that name its driver and unit. A container's `/dev` has only a few:

```console runnable
$ docker run --rm alpine:3.22 sh -c 'echo $(ls /dev)'; ls -l /dev/fuse /dev/hwrng /dev/net/tun
core fd full mqueue null ptmx pts random shm stderr stdin stdout tty urandom zero
crw-rw-rw- 1 root root 10, 229 Oct 13 07:19 /dev/fuse
crw-rw-rw- 1 root root 10, 183 Oct 13 07:19 /dev/hwrng
crw-rw-rw- 1 root root 10, 200 Oct 13 07:19 /dev/net/tun
```

- The container: **`core fd full mqueue null ptmx pts random shm stderr stdin stdout tty urandom zero`**. No `fuse`.
- The node: **`crw-rw-rw- … 10, 229 … /dev/fuse`**: a character device, major 10, minor 229, which FUSE filesystems such as sshfs use. **`10, 183`** is the hardware random number generator, **`10, 200`** the TUN device VPNs use.

Two things must be true for a process to open a device: the node exists in the container, and the container's **device cgroup** allows that type and those numbers. The rules are in the container's OCI spec, the `config.json` Docker hands to runc ([[under-the-hood]], *The OCI specs, by hand*). It lives under `/run/docker`, which only root can read, so `sudo jq`:

```console runnable
$ id=$(docker run -d --name plain alpine:3.22 sleep 1d); sudo jq -c '.linux.devices'  /run/docker/containerd/daemon/io.containerd.runtime.v2.task/moby/$id/config.json; sudo jq '.linux.resources.devices | length' /run/docker/containerd/daemon/io.containerd.runtime.v2.task/moby/$id/config.json; sudo jq -c '.linux.resources.devices[:8][]' /run/docker/containerd/daemon/io.containerd.runtime.v2.task/moby/$id/config.json
null
16
{"allow":false,"access":"rwm"}
{"allow":true,"type":"c","major":1,"minor":5,"access":"rwm"}
{"allow":true,"type":"c","major":1,"minor":3,"access":"rwm"}
{"allow":true,"type":"c","major":1,"minor":9,"access":"rwm"}
{"allow":true,"type":"c","major":1,"minor":8,"access":"rwm"}
{"allow":true,"type":"c","major":5,"minor":0,"access":"rwm"}
{"allow":true,"type":"c","major":5,"minor":1,"access":"rwm"}
{"allow":false,"type":"c","major":10,"minor":229,"access":"rwm"}
```

- **`null`**: `linux.devices`, the extra nodes to create, is empty; the runtime creates the standard ones (`null`, `zero`, `full`, `random`, `urandom`, `tty`, `console`, `ptmx`) by itself.
- **`16`** rules: the same eight, twice, as *The OCI specs, by hand* explains.
- **`{"allow":false,"access":"rwm"}`**: deny every device first, for `r`ead, `w`rite and `m`knod.
- **`1:5`**, **`1:3`**, **`1:9`**, **`1:8`**, **`5:0`**, **`5:1`**: allow `zero`, `null`, `urandom`, `random`, `tty` and `console`.
- **`{"allow":false,…"major":10,"minor":229…}`**: `/dev/fuse`, explicitly denied.

```diagram device-access
The node alone is refused; --device adds the cgroup rule; a CDI name applies what its spec lists.
```

### The node is not enough

```console runnable
$ docker run --rm -v /dev/fuse:/dev/fuse alpine:3.22 sh -c 'ls -l /dev/fuse; exec 3<>/dev/fuse && echo opened'; docker run --rm --device /dev/fuse alpine:3.22 sh -c 'ls -l /dev/fuse; exec 3<>/dev/fuse && echo opened'
crw-rw-rw-    1 root     root       10, 229 Oct  5 02:14 /dev/fuse
sh: can't create /dev/fuse: Operation not permitted
crw-rw-rw-    1 root     root       10, 229 Oct  5 18:13 /dev/fuse
opened
```

- With **`-v /dev/fuse:/dev/fuse`**, the node is there, **`10, 229`**, and opening it gives **`Operation not permitted`**: the cgroup still denies it.
- With **`--device /dev/fuse`**, the node is created (dated now: a new node, not a bind mount) and the cgroup allows it: **`opened`**.

`exec 3<>` opens the file for reading and writing, which is the moment the kernel checks the rule.

```console runnable
$ docker run --rm alpine:3.22 sh -c 'mknod /tmp/f c 10 229 && ls -l /tmp/f; exec 3<>/tmp/f && echo opened'
crw-r--r--    1 root     root       10, 229 Oct  5 18:13 /tmp/f
sh: can't create /tmp/f: Operation not permitted
```

- **`crw-r--r-- … 10, 229 … /tmp/f`**: `mknod` creates a FUSE node anywhere in the container.
- **`can't create /tmp/f: Operation not permitted`**: opening it is refused, like the bind mount.

`mknod` works because runc appends rules of its own after Docker's (from the source, runc `libcontainer/specconv/spec_linux.go`):

```go
// AllowedDevices is the set of devices which are automatically included for
// all containers.
//
// # XXX (cyphar)
//
// This behaviour is at the very least "questionable" (if not outright
// wrong) according to the runtime-spec.
//
// Yes, we have to include certain devices other than the ones the user
// specifies, but several devices listed here are not part of the spec
// (including "mknod for any device"?!). In addition, these rules are
// appended to the user-provided set which means that users *cannot disable
// this behaviour*.
//
// ... unfortunately I'm too scared to change this now because who knows how
// many people depend on this (incorrect and arguably insecure) behaviour.
var AllowedDevices = []*devices.Device{
	// allow mknod for any device
	{
		Rule: devices.Rule{
			Type:        devices.CharDevice,
			Major:       devices.Wildcard,
			Minor:       devices.Wildcard,
			Permissions: "m",
			Allow:       true,
		},
	},
	{
		Rule: devices.Rule{
			Type:        devices.BlockDevice,
			Major:       devices.Wildcard,
			Minor:       devices.Wildcard,
			Permissions: "m",
			Allow:       true,
		},
	},
```

`c *:* m` and `b *:* m` let a container create any device node (with `CAP_MKNOD`, which Docker grants by default), but `m` is not `r` or `w`: the node is useless without a rule that allows opening it.

## Only what it needs

The full form is `--device HOST[:CONTAINER[:PERMISSIONS]]`, where the permissions are `r` to read, `w` to write and `m` to create nodes, all three by default:

```console runnable
$ docker run --rm --device /dev/fuse:/dev/fuse:r alpine:3.22 sh -c 'exec 3</dev/fuse && echo opened for reading; exec 4>/dev/fuse && echo opened for writing'
opened for reading
sh: can't create /dev/fuse: Operation not permitted
```

- **`opened for reading`**, then **`Operation not permitted`** for writing: `:r` allows reading only.

```console runnable
$ id=$(docker run -d --name devs --device /dev/fuse:/dev/fuse:rw --device /dev/hwrng:/dev/rng:r alpine:3.22 sleep 1d); docker inspect -f '{{json .HostConfig.Devices}}' devs; sudo jq -c '.linux.resources.devices[-2:][]' /run/docker/containerd/daemon/io.containerd.runtime.v2.task/moby/$id/config.json; docker exec devs sh -c 'ls -l /dev/rng; head -c 16 /dev/rng | wc -c'
[{"PathOnHost":"/dev/fuse","PathInContainer":"/dev/fuse","CgroupPermissions":"rw"},{"PathOnHost":"/dev/hwrng","PathInContainer":"/dev/rng","CgroupPermissions":"r"}]
{"allow":true,"type":"c","major":10,"minor":229,"access":"rw"}
{"allow":true,"type":"c","major":10,"minor":183,"access":"r"}
crw-rw-rw-    1 root     root       10, 183 Oct  5 18:13 /dev/rng
16
```

- **`.HostConfig.Devices`**: both mappings, with their permissions. `/dev/hwrng` appears in the container as **`/dev/rng`**.
- The spec's last two rules: **`10:229 "rw"`** and **`10:183 "r"`**, appended after the deny rules. The filter applies the last matching rule.
- **`crw-rw-rw- … 10, 183 … /dev/rng`**, and **`16`** bytes read from it.

The daemon turns each mapping into a node and a rule (from the source, moby `daemon/oci_linux.go`):

```go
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

and `DevicesFromPath` reads the host's node, or walks a directory (from the source, `daemon/pkg/oci/devices_linux.go`):

```go
func DevicesFromPath(pathOnHost, pathInContainer, cgroupPermissions string) (devs []specs.LinuxDevice, devPermissions []specs.LinuxDeviceCgroup, _ error) {
	resolvedPathOnHost := pathOnHost

	// check if it is a symbolic link
	if src, e := os.Lstat(pathOnHost); e == nil && src.Mode()&os.ModeSymlink == os.ModeSymlink {
		if linkedPathOnHost, e := filepath.EvalSymlinks(pathOnHost); e == nil {
			resolvedPathOnHost = linkedPathOnHost
		}
	}

	device, err := coci.DeviceFromPath(resolvedPathOnHost)
	// if there was no error, return the device
	if err == nil {
		device.Path = pathInContainer
		return append(devs, *device), append(devPermissions, deviceCgroup(device, cgroupPermissions)), nil
	}

	// if the device is not a device node
	// try to see if it's a directory holding many devices
	if errors.Is(err, coci.ErrNotADevice) {
		// check if it is a directory
		if src, e := os.Stat(resolvedPathOnHost); e == nil && src.IsDir() {
			// mount the internal devices recursively
			// TODO check if additional errors should be handled or logged
			_ = filepath.WalkDir(resolvedPathOnHost, func(dpath string, f os.DirEntry, _ error) error {
				childDevice, e := coci.DeviceFromPath(dpath)
				if e != nil {
					// ignore the device
					return nil
				}

				// add the device to userSpecified devices
				childDevice.Path = strings.Replace(dpath, resolvedPathOnHost, pathInContainer, 1)
				devs = append(devs, *childDevice)
				devPermissions = append(devPermissions, deviceCgroup(childDevice, cgroupPermissions))

				return nil
			})
		}
	}

	if len(devs) > 0 {
		return devs, devPermissions, nil
	}

	return devs, devPermissions, fmt.Errorf("error gathering device information while adding custom device %q: %s", pathOnHost, err)
}
```

```console runnable
$ docker run --rm --device /dev/net alpine:3.22 ls -l /dev/net; docker run --rm --device /dev/nope alpine:3.22 true; docker run --rm --device /dev/fuse:/dev/fuse:x alpine:3.22 true; docker run --rm --device /dev/fuse:fuse alpine:3.22 true
total 0
crw-rw-rw-    1 root     root       10, 200 Oct  5 18:13 tun
docker: Error response from daemon: error gathering device information while adding custom device "/dev/nope": no such file or directory

Run 'docker run --help' for more information
docker: bad mode specified: x

Run 'docker run --help' for more information
docker: fuse is not an absolute path

Run 'docker run --help' for more information
```

- **`--device /dev/net`**: a directory; every device under it comes along, here **`tun`**.
- **`error gathering device information while adding custom device "/dev/nope"`**: from the daemon, the last line above.
- **`bad mode specified: x`** and **`fuse is not an absolute path`**: from the CLI, before anything is sent:

```go
	case 3:
		containerPath = split[1]
		mode = split[2]
		if isValid := validator(split[2]); !isValid {
			return val, fmt.Errorf("bad mode specified: %s", mode)
		}
		val = fmt.Sprintf("%s:%s:%s", split[0], containerPath, mode)
	}

	if !path.IsAbs(containerPath) {
		return val, fmt.Errorf("%s is not an absolute path", containerPath)
	}
	return val, nil
}
```

### Devices that come later

A device that appears after the container starts, such as a USB adapter plugged in later, cannot be named at `docker run`. `--device-cgroup-rule` allows a type and numbers in advance, and a bind mount brings the nodes in, usually of a directory such as `/dev/bus/usb`:

```console runnable
$ docker run --rm --device-cgroup-rule 'c 10:229 rw' -v /dev/fuse:/dev/fuse alpine:3.22 sh -c 'exec 3<>/dev/fuse && echo opened'; docker run --rm --device-cgroup-rule 'c 10:229 rwx' alpine:3.22 true
opened
invalid argument "c 10:229 rwx" for "--device-cgroup-rule" flag: invalid device cgroup format 'c 10:229 rwx'

Usage:  docker run [OPTIONS] IMAGE [COMMAND] [ARG...]

Run 'docker run --help' for more information
```

- **`opened`**: the rule `c 10:229 rw` plus the bind mount.
- **`invalid device cgroup format 'c 10:229 rwx'`**: the format is `TYPE MAJOR:MINOR ACCESS`, with `a` for all types and `*` for any number. The daemon checks it with the same expression (from the source, `daemon/pkg/oci/oci.go`):

```go
var deviceCgroupRuleRegex = lazyregexp.New("^([acb]) ([0-9]+|\\*):([0-9]+|\\*) ([rwm]{1,3})$")

// AppendDevicePermissionsFromCgroupRules takes rules for the devices cgroup to append to the default set
func AppendDevicePermissionsFromCgroupRules(devPermissions []specs.LinuxDeviceCgroup, rules []string) ([]specs.LinuxDeviceCgroup, error) {
	for _, deviceCgroupRule := range rules {
		ss := deviceCgroupRuleRegex.FindAllStringSubmatch(deviceCgroupRule, -1)
		if len(ss) == 0 || len(ss[0]) != 5 {
			return nil, fmt.Errorf("invalid device cgroup rule format: '%s'", deviceCgroupRule)
		}
		matches := ss[0]
```

### The device and nothing else

`--privileged` would also open `/dev/fuse`, along with every other device on the host:

```console runnable
$ docker run --rm alpine:3.22 sh -c 'ls /dev | wc -l'; docker run --rm --privileged alpine:3.22 sh -c 'ls /dev | wc -l; ls -l /dev/fuse /dev/vda'
15
167
crw-rw-rw-    1 root     root       10, 229 Oct  5 18:13 /dev/fuse
brw-rw-rw-    1 root     root      254,   0 Oct  5 18:13 /dev/vda
```

- **`15`** entries in a normal container's `/dev`, **`167`** in a privileged one, including **`/dev/vda`**, the node's whole disk. [[security]] shows why that, with every capability and no seccomp filter, is a last resort.

Name the device, and add only what else the program needs. A FUSE filesystem also has to be mounted, which takes `CAP_SYS_ADMIN`. A bare FUSE mount (no filesystem daemon behind it, unmounted at once) shows that each part alone fails:

```console runnable
$ for o in '--device /dev/fuse' '--cap-add SYS_ADMIN' '--device /dev/fuse --cap-add SYS_ADMIN'; do echo "== $o"; docker run --rm $o alpine:3.22 sh -c '[ -c /dev/fuse ] || { echo no /dev/fuse; exit 1; }; mkdir /mnt/f; exec 3<>/dev/fuse; mount -t fuse lab /mnt/f -o fd=3,rootmode=40000,user_id=0,group_id=0 && grep /mnt/f /proc/mounts && umount /mnt/f && echo unmounted'; done
== --device /dev/fuse
mount: permission denied (are you root?)
== --cap-add SYS_ADMIN
no /dev/fuse
== --device /dev/fuse --cap-add SYS_ADMIN
lab /mnt/f fuse rw,relatime,user_id=0,group_id=0 0 0
unmounted
```

- **`--device /dev/fuse`** alone: **`mount: permission denied`**, no capability to mount.
- **`--cap-add SYS_ADMIN`** alone: **`no /dev/fuse`**.
- Both: **`lab /mnt/f fuse rw,relatime,…`**, mounted, then **`unmounted`**. On hosts with AppArmor, Docker's default profile denies mounts too, and a real FUSE container also needs `--security-opt apparmor=unconfined`.

```quiz
id: bind-device
question: "`docker run -v /dev/ttyUSB0:/dev/ttyUSB0 app` starts, but the app fails with `Operation not permitted` on the serial port. Why?"
options:
  - text: "The bind mount brings the node, but the container's device cgroup does not allow that device"
    correct: true
  - text: "The container runs as root, which may not use devices"
    why: "Root in a container can use every device its cgroup allows."
  - text: "Serial ports need a GPU runtime"
    why: "Any character device works with --device."
  - text: "The node must be created with mknod first"
    why: "A created node is refused the same way, as `/tmp/f` showed."
explain: "Use --device /dev/ttyUSB0, or a --device-cgroup-rule for devices that come and go."
```

```command
id: device-read
question: "Run **reader** from `alpine:3.22`, detached, running `sleep 1d`, with the host's random number generator `/dev/hwrng` at `/dev/rng` in the container, for reading only."
accept:
  - docker run -d --name reader --device /dev/hwrng:/dev/rng:r alpine:3.22 sleep 1d
  - docker run -d --device /dev/hwrng:/dev/rng:r --name reader alpine:3.22 sleep 1d
pattern: '^(?=.*\s-d\b)(?=.*\s--name[ =]reader\b)(?=.*\s--device[ =]/dev/hwrng:/dev/rng:r\s)docker run .*\salpine(:\S+)? sleep 1d$'
placeholder: docker run …
```

## CDI: devices described by a file

A GPU needs more than a device node: driver libraries mounted from the host, environment variables, sometimes a hook that runs before the container starts. The **Container Device Interface** (CDI) puts that in a spec file, which the vendor's tools write to `/etc/cdi` or `/var/run/cdi`. NVIDIA's is made with `nvidia-ctk cdi generate`.

```console runnable
$ docker info | grep -A2 'CDI spec'; docker info -f '{{json .DiscoveredDevices}}'; ls /etc/cdi /var/run/cdi
 CDI spec directories:
  /etc/cdi
  /var/run/cdi
null
ls: cannot access '/etc/cdi': No such file or directory
ls: cannot access '/var/run/cdi': No such file or directory
```

- **`CDI spec directories`**: the two directories the daemon watches.
- **`null`**: no devices discovered, since neither directory exists yet.

A spec names a **kind**, `vendor/class`, and its devices; each device lists the **container edits** it brings. This one, written by hand, describes `/dev/fuse`:

```console runnable
$ cat /etc/cdi/lab.yaml; sleep 1; docker info -f '{{json .DiscoveredDevices}}'
cdiVersion: "0.6.0"
kind: lab.example/fuse
devices:
  - name: fuse
    containerEdits:
      deviceNodes:
        - path: /dev/fuse
      env:
        - FUSE_DEVICE=/dev/fuse
[{"Source":"cdi","ID":"lab.example/fuse=fuse"}]
```

- **`[{"Source":"cdi","ID":"lab.example/fuse=fuse"}]`**: one second later, the daemon has found it. No restart, no reload.

`--device` takes the fully qualified name, `kind=name`:

```console runnable
$ docker run --rm --device lab.example/fuse=fuse alpine:3.22 sh -c 'echo $FUSE_DEVICE; ls -l /dev/fuse; exec 3<>/dev/fuse && echo opened'; docker run --rm --device lab.example/fuse=nope alpine:3.22 true
/dev/fuse
crw-rw-rw-    1 root     root       10, 229 Oct  5 18:13 /dev/fuse
opened
docker: Error response from daemon: CDI device injection failed: unresolvable CDI devices lab.example/fuse=nope

Run 'docker run --help' for more information
```

- **`/dev/fuse`** (the variable), the node, and **`opened`**: every edit applied.
- **`unresolvable CDI devices lab.example/fuse=nope`**: a name the specs do not define.

The daemon hands the names to the CDI library, which edits the OCI spec (from the source, `daemon/cdi.go`):

```go
// injectCDIDevices injects a set of CDI devices into the specified OCI specification.
func (c *cdiHandler) injectCDIDevices(s *specs.Spec, dev *deviceInstance) error {
	if dev.req.Count != 0 {
		return errdefs.InvalidParameter(errors.New("unexpected count in CDI device request"))
	}
	if len(dev.req.Options) > 0 {
		return errdefs.InvalidParameter(errors.New("unexpected options in CDI device request"))
	}

	cdiDeviceNames := dev.req.DeviceIDs
	if len(cdiDeviceNames) == 0 {
		return nil
	}

	_, err := c.registry.InjectDevices(s, cdiDeviceNames...)
	if err != nil {
		if rerrs := c.getErrors(); rerrs != nil {
			// We log the errors that may have been generated while refreshing the CDI registry.
			// These may be due to malformed specifications or device name conflicts that could be
			// the cause of an injection failure.
			log.G(context.TODO()).WithError(rerrs).Warning("Refreshing the CDI registry generated errors")
		}

		return fmt.Errorf("CDI device injection failed: %w", err)
	}

	return nil
}
```

### What the container keeps

```console runnable
$ id=$(docker run -d --name cdi1 --device lab.example/fuse=fuse alpine:3.22 sleep 1d); docker inspect -f '{{json .HostConfig.DeviceRequests}} {{json .HostConfig.Devices}}' cdi1; sudo jq -c '[.process.env[] | select(startswith("FUSE"))], .linux.devices, .linux.resources.devices[-1]' /run/docker/containerd/daemon/io.containerd.runtime.v2.task/moby/$id/config.json
[{"Driver":"cdi","Count":0,"DeviceIDs":["lab.example/fuse=fuse"],"Capabilities":null,"Options":null}] []
["FUSE_DEVICE=/dev/fuse"]
[{"path":"/dev/fuse","type":"c","major":10,"minor":229,"fileMode":438}]
{"allow":true,"type":"c","major":10,"minor":229,"access":"rwm"}
```

- **`"Driver":"cdi"`**, **`"DeviceIDs":["lab.example/fuse=fuse"]`**: the container records the request as a **device request**, not under `Devices` (**`[]`**).
- In `config.json`: **`FUSE_DEVICE=/dev/fuse`** in the process environment, the node in **`linux.devices`** (`fileMode` 438 is 0666), and the rule **`10:229 "rwm"`**.

```console runnable
$ docker inspect -f '{{json .Config.Env}}' cdi1; docker exec cdi1 sh -c 'env | grep -c FUSE; xargs -0 -n1 < /proc/1/environ | grep FUSE'
["PATH=/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin"]
0
FUSE_DEVICE=/dev/fuse
```

- **`.Config.Env`** has only `PATH`, and **`0`** for `env | grep -c FUSE` in `docker exec`: the variable went to the main process only.
- **`FUSE_DEVICE=/dev/fuse`** in `/proc/1/environ`.

Since the request is stored, not the edits, the spec is read again at each start:

```console runnable
$ sudo sed -i 's|FUSE_DEVICE=/dev/fuse|FUSE_DEVICE=/dev/fuse (v2)|' /etc/cdi/lab.yaml; sleep 1; docker exec cdi1 sh -c 'xargs -0 -n1 < /proc/1/environ | grep FUSE'; docker restart -t 0 cdi1 > /dev/null; docker exec cdi1 sh -c 'xargs -0 -n1 < /proc/1/environ | grep FUSE'
FUSE_DEVICE=/dev/fuse
FUSE_DEVICE=/dev/fuse (v2)
```

- **`FUSE_DEVICE=/dev/fuse`**: the running process kept its environment after the spec changed.
- **`FUSE_DEVICE=/dev/fuse (v2)`**: after `docker restart`, the new spec applied.

```console runnable
$ docker stop -t 0 cdi1 > /dev/null; sudo mv /etc/cdi/lab.yaml /home/learner/lab/; sleep 1; docker start cdi1; sudo mv /home/learner/lab/lab.yaml /etc/cdi/; sleep 1; docker start cdi1
Error response from daemon: CDI device injection failed: unresolvable CDI devices lab.example/fuse=fuse
failed to start containers: cdi1
cdi1
```

- **`unresolvable CDI devices lab.example/fuse=fuse`**, **`failed to start containers: cdi1`**: with the spec gone, the container cannot start.
- **`cdi1`**: back again, and it starts.

```console runnable
$ cat /etc/cdi/broken.yaml; sleep 1; docker info 2>&1 | grep -i 'cdi:'; docker info -f '{{json .DiscoveredDevices}}'
cdiVersion: "0.6.0"
kind: broken
devices: []
  cdi: lab.example/fuse=fuse
CDI: Error associated with spec file /etc/cdi/broken.yaml: failed to load CDI Spec invalid CDI Spec: invalid vendor. empty name
[{"Source":"cdi","ID":"lab.example/fuse=fuse"}]
```

- **`invalid vendor. empty name`**: `broken` is not a `vendor/class` kind. The spec is skipped and `docker info` reports it; the other spec still works.

```quiz
id: cdi-needs
question: "What must exist before `docker run --device acme.com/fpga=card0 …` works?"
options:
  - text: "A CDI spec in /etc/cdi or /var/run/cdi with the kind acme.com/fpga and a device named card0"
    correct: true
  - text: "A device node called /dev/acme.com/fpga=card0"
    why: "A CDI name is not a path; the spec says which nodes to create."
  - text: "An entry for acme.com in daemon.json, and a restart"
    why: "The daemon found `lab.example/fuse` a second after the file appeared."
  - text: "The NVIDIA Container Toolkit"
    why: "CDI is vendor-neutral; the toolkit writes specs for NVIDIA devices only."
explain: "The name is kind=device, looked up in the spec files when the container starts."
```

## GPUs

`--gpus` asks for GPUs: `--gpus all`, a number such as `--gpus 2`, or particular ones with `--gpus '"device=0,2"'`. The host needs the vendor's driver and, for NVIDIA, the **NVIDIA Container Toolkit**. On this node there is no GPU:

```console runnable
$ docker run --rm --gpus all alpine:3.22 true
docker: Error response from daemon: failed to discover GPU vendor from CDI: no known GPU vendor found

Run 'docker run --help' for more information
```

What the CLI stores for each form:

```console runnable
$ docker create --name g1 --gpus all alpine:3.22 true > /dev/null; docker create --name g2 --gpus 2 alpine:3.22 true > /dev/null; docker create --name g3 --gpus '"device=0,2"' alpine:3.22 true > /dev/null; docker create --name g4 --gpus 'count=1,capabilities=compute' alpine:3.22 true > /dev/null; for c in g1 g2 g3 g4; do docker inspect -f '{{.Name}} {{json .HostConfig.DeviceRequests}}' $c; done
/g1 [{"Driver":"","Count":-1,"DeviceIDs":null,"Capabilities":[["gpu"]],"Options":{}}]
/g2 [{"Driver":"","Count":2,"DeviceIDs":null,"Capabilities":[["gpu"]],"Options":{}}]
/g3 [{"Driver":"","Count":0,"DeviceIDs":["0","2"],"Capabilities":[["gpu"]],"Options":{}}]
/g4 [{"Driver":"","Count":1,"DeviceIDs":null,"Capabilities":[["compute","gpu"]],"Options":{}}]
```

- **`all`**: **`"Count":-1`**. **`2`**: **`"Count":2`**. **`"device=0,2"`**: **`"DeviceIDs":["0","2"]`**, with the extra quotes so the comma stays inside one CSV field.
- **`"Capabilities":[["gpu"]]`** every time; `capabilities=compute` adds to it.

The CLI parses the value as CSV (from the source, docker/cli `opts/gpus.go`):

```go
func (o *GpuOpts) Set(value string) error {
	csvReader := csv.NewReader(strings.NewReader(value))
	fields, err := csvReader.Read()
	if err != nil {
		return err
	}

	req := container.DeviceRequest{}

	seen := map[string]struct{}{}
	// Set writable as the default
	for _, field := range fields {
		key, val, withValue := strings.Cut(field, "=")
		if _, ok := seen[key]; ok {
			return fmt.Errorf("gpu request key '%s' can be specified only once", key)
		}
		seen[key] = struct{}{}

		if !withValue {
			seen["count"] = struct{}{}
			req.Count, err = parseCount(key)
			if err != nil {
				return err
			}
			continue
		}

		switch key {
		case "driver":
			req.Driver = val
		case "count":
			req.Count, err = parseCount(val)
			if err != nil {
				return err
			}
		case "device":
			req.DeviceIDs = strings.Split(val, ",")
		case "capabilities":
			req.Capabilities = [][]string{append(strings.Split(val, ","), "gpu")}
		case "options":
			r := csv.NewReader(strings.NewReader(val))
			optFields, err := r.Read()
			if err != nil {
				return fmt.Errorf("failed to read gpu options: %w", err)
			}
			req.Options = ConvertKVStringsToMap(optFields)
```

```console runnable
$ docker start g2; docker run --rm --gpus 'count=1,device=0' alpine:3.22 true; docker rm -v g1 g2 g3 g4 > /dev/null
Error response from daemon: failed to discover GPU vendor from CDI: no known GPU vendor found
failed to start containers: g2
docker: Error response from daemon: failed to discover GPU vendor from CDI: no known GPU vendor found

Run 'docker run --help' for more information
```

- Creating them worked; **starting** one fails with the same error. So does `count=1,device=0`, which the daemon would refuse anyway (`errConflictCountDeviceIDs` in the source below, "cannot set both Count and DeviceIDs on device request"), but the vendor lookup comes first.

The daemon finds a driver whose capabilities match `gpu` (from the source, `daemon/devices.go`):

```go
func getFirstAvailableVendor(vendorList []string) (string, error) {
	knownVendors := []string{"nvidia.com", "amd.com"}
	for _, vendor := range knownVendors {
		if slices.Contains(vendorList, vendor) {
			return vendor, nil
		}
	}
	return "", errors.New("no known GPU vendor found")
}

func (daemon *Daemon) handleDevice(req container.DeviceRequest, spec *specs.Spec) error {
	if req.Driver == "" {
		// If no driver is explicitly requested, we iterate over the registered
		// drivers and attempt to match on capabilities.
		for driver, dd := range deviceDrivers {
			if selected := dd.capset.Match(req.Capabilities); selected != nil {
				log.G(context.TODO()).WithFields(log.Fields{
					"driver": driver,
					"capabilities": map[string]any{
						"requested": req.Capabilities,
						"selected":  selected,
					},
				}).Debug("Selecting device driver by capabilities")
				return dd.updateSpec(spec, &deviceInstance{req: req, selectedCaps: selected})
			}
		}
	} else if dd := deviceDrivers[req.Driver]; dd != nil {
		selected := dd.capset.Match(req.Capabilities)
		// If a driver is explicitly requested and registered, then we use the
		// specified driver, ignoring the capabilities.
		log.G(context.TODO()).WithFields(log.Fields{
			"driver": req.Driver,
			"capabilities": map[string]any{
				"requested": req.Capabilities,
				"selected":  selected,
			},
		}).Debug("Selecting device driver by driver name; possibly ignoring capabilities")
		return dd.updateSpec(spec, &deviceInstance{req: req, selectedCaps: selected})
	}

	return incompatibleDeviceRequest{req.Driver, req.Capabilities}
}
```

The drivers are registered at startup: NVIDIA's if its binaries are installed, otherwise AMD's when CDI is available (from the source, `daemon/devices_linux.go` and `daemon/devices_amd_linux.go`):

```go
func RegisterGPUDeviceDrivers(cdiCache *cdi.Cache) {
	// Register NVIDIA device drivers.
	if nvidiaDrivers := getNVIDIADeviceDrivers(); len(nvidiaDrivers) > 0 {
		for name, driver := range nvidiaDrivers {
			registerDeviceDriver(name, driver)
		}
		return
	}

	// Register AMD driver if AMD CDI spec or helper binary is present.
	if amdDriver := getAMDDeviceDrivers(cdiCache); amdDriver != nil {
		registerDeviceDriver("amd", amdDriver)
		return
	}
}
```

```go
func createAMDCDIUpdater(cdiCache *cdi.Cache) func(*specs.Spec, *deviceInstance) error {
	return func(s *specs.Spec, dev *deviceInstance) error {
		vendor, err := getFirstAvailableVendor(cdiCache.ListVendors())
		if err != nil {
			return fmt.Errorf("failed to discover GPU vendor from CDI: %w", err)
		}

		if vendor != "amd.com" {
			return errors.New("AMD CDI spec not found")
		}

		injector := &cdiDeviceInjector{
			defaultCDIDeviceKind: "amd.com/gpu",
		}
		return injector.injectDevices(s, dev)
	}
}

func getAMDDeviceDrivers(cdiCache *cdi.Cache) *deviceDriver {
	var composite firstSuccessfulUpdater

	if cdiCache != nil {
		composite = append(composite, createAMDCDIUpdater(cdiCache))
	}

	if _, err := exec.LookPath(amdContainerRuntimeExecutableName); err == nil {
		composite = append(composite, setAMDGPUs)
	}

	if len(composite) == 0 {
		return nil
	}

	// We do not support specifying driver with device requests for AMD GPUs.
	// Hence only use the composite updater and try cdi and runtime driver in sequence
	// based on availability.
	capset := capabilities.Set{"gpu": struct{}{}, "amd": struct{}{}}
	return &deviceDriver{
		capset:     capset,
		updateSpec: composite.updateSpec,
	}
}
```

So on this node `--gpus` reached the AMD driver, which looks for a CDI vendor it knows and finds none: `failed to discover GPU vendor from CDI`. When it finds one, a count becomes device names `0`, `1`, …, `all` stays `all`, and each is prefixed with the default kind (from the source, `daemon/devices_nvidia_linux.go`):

```go
func getRequestedDevicesIDs(req container.DeviceRequest) ([]string, error) {
	if req.Count != 0 && len(req.DeviceIDs) > 0 {
		return nil, errConflictCountDeviceIDs
	}

	switch {
	case len(req.DeviceIDs) > 0:
		return req.DeviceIDs, nil
	case req.Count > 0:
		return countToDevices(req.Count), nil
	case req.Count < 0:
		return []string{"all"}, nil
	case req.Count == 0:
		return nil, nil
	}
	return nil, nil
}

// countToDevices returns the list 0, 1, ... count-1 of deviceIDs.
func countToDevices(count int) []string {
	devices := make([]string, count)
	for i := range devices {
		devices[i] = strconv.Itoa(i)
	}
	return devices
}
```

```go
func (i *cdiDeviceInjector) normalizeDeviceID(deviceID string) string {
	// if deviceID is of the form vendor.com/class=name, we return it as-is.
	// TODO: We should ideally use the parser from the tags.cncf.io/cdi packages.
	if _, _, ok := strings.Cut(deviceID, "="); ok {
		return deviceID
	}

	return i.defaultCDIDeviceKind + "=" + deviceID
}
```

A stand-in spec that claims the `amd.com/gpu` kind, with no GPU behind it, shows the mapping:

```console runnable
$ cat /etc/cdi/gpu-lab.yaml; sleep 1; docker run --rm --gpus 1 alpine:3.22 sh -c 'echo $GPU_LAB'; docker run --rm --gpus all alpine:3.22 true
cdiVersion: "0.6.0"
kind: amd.com/gpu
devices:
  - name: "0"
    containerEdits:
      env:
        - GPU_LAB=stand-in for GPU 0
stand-in for GPU 0
docker: Error response from daemon: CDI device injection failed: unresolvable CDI devices amd.com/gpu=all

Run 'docker run --help' for more information
```

- **`--gpus 1`** became `amd.com/gpu=0`, and the container got that device's edits: **`stand-in for GPU 0`**.
- **`--gpus all`** became **`amd.com/gpu=all`**, which this spec does not define. NVIDIA's generated spec has an `all` device.

On a host with an NVIDIA GPU and the toolkit, `docker run --rm --gpus all ubuntu nvidia-smi` lists the GPUs the container sees, and `--device nvidia.com/gpu=all` is the CDI way of asking for the same thing. Compose asks for GPUs under `deploy.resources.reservations.devices`, and Docker Desktop on Windows passes NVIDIA GPUs through WSL 2.

```console runnable
$ docker rm -f -v cdi1 > /dev/null; sudo rm -rf /etc/cdi; sleep 1; docker info -f '{{json .DiscoveredDevices}}'
null
```

- **`null`**: the specs are gone and the daemon has forgotten the device.

## Ulimits

Ulimits are the kernel's per-process limits (`getrlimit(2)`), which `ulimit` shows in a shell: open files, processes, core dump size, locked memory. Each has a **soft** limit, which applies, and a **hard** limit, up to which a process may raise its soft one.

```console runnable
$ docker run --rm alpine:3.22 sh -c 'ulimit -n; ulimit -Hn; ulimit -c; ulimit -u'; grep -E 'open files|processes|core' /proc/$(pidof dockerd)/limits
1048576
1048576
0
unlimited
Max core file size        0                    unlimited            bytes
Max processes             unlimited            unlimited            processes
Max open files            1048576              1048576              files
```

- **`1048576`** open files, soft and hard; core dumps **`0`**; processes **`unlimited`**.
- The same numbers as dockerd's own **`Max open files 1048576 1048576`**.

```console runnable
$ id=$(docker run -d --name plain alpine:3.22 sleep 1d); sudo jq -c '.process.rlimits' /run/docker/containerd/daemon/io.containerd.runtime.v2.task/moby/$id/config.json; for p in $(pidof containerd) $(docker inspect -f '{{.State.Pid}}' plain); do grep 'open files' /proc/$p/limits; done
null
Max open files            1048576              1048576              files
Max open files            1048576              1048576              files
```

- **`null`**: Docker sets no rlimits in the spec, so the container inherits them from containerd and the shim: **`1048576`** for containerd and for the container's process.

```console runnable
$ docker run --rm --ulimit nofile=1024:2048 alpine:3.22 sh -c 'exec 2>&1; ulimit -n; ulimit -Hn; ulimit -n 2048 && echo raised to 2048; ulimit -n 4096'
1024
2048
raised to 2048
sh: error setting limit: Operation not permitted
```

- **`1024`**, **`2048`**: `--ulimit nofile=1024:2048` sets soft and hard.
- **`raised to 2048`**: up to the hard limit, a process raises its own soft limit.
- **`error setting limit: Operation not permitted`** for 4096: past the hard limit takes `CAP_SYS_RESOURCE`, which containers do not have. Even root in the container stops here.

```console runnable
$ docker run --rm --ulimit nofile=4096:1024 alpine:3.22 true; docker run --rm --ulimit files=10 alpine:3.22 true; docker run --rm --ulimit nofile=64 alpine:3.22 sh -c 'ulimit -n; ulimit -Hn'; docker run --rm --ulimit nofile=10 alpine:3.22 true
invalid argument "nofile=4096:1024" for "--ulimit" flag: ulimit soft limit must be less than or equal to hard limit: 4096 > 1024

Usage:  docker run [OPTIONS] IMAGE [COMMAND] [ARG...]

Run 'docker run --help' for more information
invalid argument "files=10" for "--ulimit" flag: invalid ulimit type: files

Usage:  docker run [OPTIONS] IMAGE [COMMAND] [ARG...]

Run 'docker run --help' for more information
64
64
docker: Error response from daemon: failed to create task for container: failed to create shim task: OCI runtime create failed: runc create failed: unable to start container process: error during container init: procReady not received

Run 'docker run --help' for more information
```

- **`ulimit soft limit must be less than or equal to hard limit: 4096 > 1024`**: refused by the CLI.
- **`invalid ulimit type: files`**: the names are those of `setrlimit`, without `RLIMIT_` and in lower case (from the source, docker/go-units `ulimit.go`):

```go
var ulimitNameMapping = map[string]int{
	//"as":         rlimitAs, // Disabled since this doesn't seem usable with the way Docker inits a container.
	"core":       rlimitCore,
	"cpu":        rlimitCPU,
	"data":       rlimitData,
	"fsize":      rlimitFsize,
	"locks":      rlimitLocks,
	"memlock":    rlimitMemlock,
	"msgqueue":   rlimitMsgqueue,
	"nice":       rlimitNice,
	"nofile":     rlimitNofile,
	"nproc":      rlimitNproc,
	"rss":        rlimitRss,
	"rtprio":     rlimitRtprio,
	"rttime":     rlimitRttime,
	"sigpending": rlimitSigpending,
	"stack":      rlimitStack,
}

```

- **`64`**, **`64`**: a single number sets both.
- **`procReady not received`**: with only 10 open files, runc's own setup in the container fails. Limits apply from the very start of the container's init.

```console runnable
$ id=$(docker run -d --name lim --ulimit nofile=1024:2048 --ulimit core=-1 alpine:3.22 sleep 1d); docker inspect -f '{{json .HostConfig.Ulimits}}' lim; sudo jq -c '.process.rlimits' /run/docker/containerd/daemon/io.containerd.runtime.v2.task/moby/$id/config.json
[{"Name":"core","Hard":-1,"Soft":-1},{"Name":"nofile","Hard":2048,"Soft":1024}]
[{"type":"RLIMIT_CORE","hard":18446744073709551615,"soft":18446744073709551615},{"type":"RLIMIT_NOFILE","hard":2048,"soft":1024}]
```

- **`HostConfig.Ulimits`**: what was asked, with **`-1`** for unlimited.
- **`.process.rlimits`**: `RLIMIT_CORE` with **`18446744073709551615`**, the largest 64-bit value, which the kernel reads as infinity.

```go
func withRlimits(daemon *Daemon, daemonCfg *dconfig.Config, c *container.Container) coci.SpecOpts {
	return func(ctx context.Context, _ coci.Client, _ *containers.Container, s *coci.Spec) error {
		var rlimits []specs.POSIXRlimit

		// We want to leave the original HostConfig alone so make a copy here
		hostConfig := *c.HostConfig
		// Merge with the daemon defaults
		daemon.mergeUlimits(&hostConfig, daemonCfg)
		for _, ul := range hostConfig.Ulimits {
			rlimits = append(rlimits, specs.POSIXRlimit{
				Type: "RLIMIT_" + strings.ToUpper(ul.Name),
				Soft: uint64(ul.Soft),
				Hard: uint64(ul.Hard),
			})
		}

		if s.Process == nil {
			s.Process = &specs.Process{}
		}
		s.Process.Rlimits = rlimits
		return nil
```

(from the source, `daemon/oci_linux.go`).

### nproc counts the user, not the container

**`nproc` is not a per-container limit.** It counts every process and thread of the user ID, in all containers and on the host, which is why containers with the same `--user` affect each other:

```console runnable
$ docker run -d --name crowd --user 12345 alpine:3.22 sh -c 'for i in 1 2 3 4 5 6 7 8 9 10; do sleep 1d & done; wait' > /dev/null; sleep 1; ps -u 12345 -o pid= | wc -l; docker run --rm --user 12345 --ulimit nproc=8 alpine:3.22 echo started; docker run --rm --user 12346 --ulimit nproc=8 alpine:3.22 echo started
11
exec /bin/echo: resource temporarily unavailable
started
```

- **`11`**: `crowd` runs 11 processes as UID 12345 (a shell and ten `sleep`).
- **`exec /bin/echo: resource temporarily unavailable`**: a new container as the same UID, with `nproc=8`, cannot even start its command.
- **`started`**: the same limit for UID 12346, which has no processes yet.

To cap a container's processes, use `--pids-limit` from *Resource limits*, which counts per container.

### The daemon's default

The daemon's defaults come from `default-ulimits` in `/etc/docker/daemon.json`, the daemon's configuration file that [[engine-administration]] covers:

```console runnable
$ docker rm -f -v crowd lim plain > /dev/null; docker run -d --name before alpine:3.22 sleep 1d > /dev/null; jq '. + {"default-ulimits": {"nofile": {"Name": "nofile", "Soft": 4096, "Hard": 65536}}}' /etc/docker/daemon.json > /home/learner/lab/d.json && sudo cp /home/learner/lab/d.json /etc/docker/daemon.json && rm /home/learner/lab/d.json; cat /etc/docker/daemon.json
{
  "hosts": [
    "unix:///var/run/docker.sock"
  ],
  "registry-mirrors": [
    "http://mirror:5000"
  ],
  "default-ulimits": {
    "nofile": {
      "Name": "nofile",
      "Soft": 4096,
      "Hard": 65536
    }
  }
}
```

```console runnable
$ sudo sandbox-dockerd reload; sleep 1; docker run --rm alpine:3.22 sh -c 'ulimit -n; ulimit -Hn'
1048576
1048576
```

- **`1048576`**: after a reload, nothing changed. `default-ulimits` is not among the settings a reload applies (from the source, `daemon/reload.go`):

```go
	var txn reloadTxn
	for _, reload := range []func(txn *reloadTxn, newCfg *configStore, conf *config.Config, attributes map[string]string) error{
		// TODO(thaJeztah): most of these are defined as method, but don't use the daemon receiver; consider making them regular functions.
		daemon.reloadPlatform,
		daemon.reloadDebug,
		daemon.reloadMaxConcurrentDownloadsAndUploads,
		daemon.reloadMaxDownloadAttempts,
		daemon.reloadShutdownTimeout,
		daemon.reloadDefaultStopTimeout,
		daemon.reloadFeatures,
		daemon.reloadLabels,
		daemon.reloadRegistryConfig,
		daemon.reloadLiveRestore,
		daemon.reloadNetworkDiagnosticPort,
		daemon.reloadNRI,
	} {
```

```console runnable
$ sudo sandbox-dockerd restart > /dev/null 2>&1; docker run --rm alpine:3.22 sh -c 'ulimit -n; ulimit -Hn'; docker run --rm --ulimit nofile=1024 alpine:3.22 sh -c 'ulimit -n; ulimit -Hn'
4096
65536
1024
1024
```

- **`4096`**, **`65536`**: after a **restart**, new containers get the default.
- **`1024`**, **`1024`**: `--ulimit` overrides it, per limit.

The defaults are merged in when a container **starts**, not when it is created:

```go
// mergeUlimits merge the Ulimits from HostConfig with daemon defaults, and update HostConfig
func (daemon *Daemon) mergeUlimits(c *containertypes.HostConfig, daemonCfg *dconfig.Config) {
	ulimits := c.Ulimits
	// Merge ulimits with daemon defaults
	ulIdx := make(map[string]struct{})
	for _, ul := range ulimits {
		ulIdx[ul.Name] = struct{}{}
	}
	for name, ul := range daemonCfg.Ulimits {
		if _, exists := ulIdx[name]; !exists {
			ulimits = append(ulimits, ul)
		}
	}
	c.Ulimits = ulimits
}
```

```console runnable
$ docker ps -a --filter name=before --format '{{.Names}}: {{.Status}}'; docker start before > /dev/null; docker exec before sh -c 'ulimit -n'; docker inspect -f '{{json .HostConfig.Ulimits}}' before; sudo jq -c '.process.rlimits' /run/docker/containerd/daemon/io.containerd.runtime.v2.task/moby/$(docker inspect -f '{{.Id}}' before)/config.json
before: Exited (137) 2 seconds ago
4096
[{"Name":"nofile","Hard":65536,"Soft":4096}]
[{"type":"RLIMIT_NOFILE","hard":65536,"soft":4096}]
```

- **`before`** was created before the change, and stopped by the daemon's restart (**`137`**: `sleep` ignores SIGTERM as PID 1).
- **`4096`**: started again, it has the new default.
- **`[{"Name":"nofile","Hard":65536,"Soft":4096}]`**: `docker inspect` shows the default as if it had been asked for. Inspect merges the defaults into what it shows (from the source, `daemon/inspect.go`):

```go
func (daemon *Daemon) getInspectData(daemonCfg *config.Config, ctr *container.Container) (_ *containertypes.InspectResponse, desiredMACAddress networktypes.HardwareAddr, _ error) {
	// make a copy to play with
	hostConfig := *ctr.HostConfig

	// Add information for legacy links
	children := daemon.linkIndex.children(ctr)
	hostConfig.Links = nil // do not expose the internal structure
	for linkAlias, child := range children {
		hostConfig.Links = append(hostConfig.Links, fmt.Sprintf("%s:%s", child.Name, linkAlias))
	}

	// We merge the Ulimits from hostConfig with daemon default
	daemon.mergeUlimits(&hostConfig, daemonCfg)
```

```console runnable
$ sudo sandbox-dockerd config-reset > /dev/null 2>&1; cat /etc/docker/daemon.json; docker run --rm alpine:3.22 sh -c 'ulimit -n'; docker rm -f -v before > /dev/null
{
  "hosts": ["unix:///var/run/docker.sock"],
  "registry-mirrors": ["http://mirror:5000"]
}
1048576
```

- Back to the default `daemon.json`, and **`1048576`** again.

```quiz
id: nproc-shared
question: "Three services run as user 1000 in separate containers, each with `--ulimit nproc=200`. One of them starts 250 threads. What happens?"
options:
  - text: "New processes and threads of user 1000 fail in all three containers until the count drops"
    correct: true
  - text: "Only the busy container is affected"
    why: "RLIMIT_NPROC counts the user ID's processes everywhere, as `crowd` showed."
  - text: "Nothing: nproc counts processes, not threads"
    why: "Threads count too."
  - text: "The busy container is killed"
    why: "Only the fork or exec that goes over the limit fails."
explain: "--pids-limit counts per container, which is what you want."
```

## Disk I/O

`--device-read-bps` and `--device-write-bps` throttle bytes per second; `--device-read-iops` and `--device-write-iops` throttle operations per second. All four take one block device, the disk that holds the data. On this node it is `/dev/vda`; `df` shows yours.

```console runnable
$ docker run --rm alpine:3.22 dd if=/dev/zero of=/tmp/f bs=1M count=20 oflag=direct; docker run --rm --device-write-bps /dev/vda:2mb alpine:3.22 sh -c 'cat /sys/fs/cgroup/io.max; dd if=/dev/zero of=/tmp/f bs=1M count=20 oflag=direct'
20+0 records in
20+0 records out
20971520 bytes (20.0MB) copied, 0.015381 seconds, 1.3GB/s
254:0 rbps=max wbps=2097152 riops=max wiops=max
20+0 records in
20+0 records out
20971520 bytes (20.0MB) copied, 9.994153 seconds, 2.0MB/s
```

- **`1.3GB/s`** without a limit. `oflag=direct` bypasses the page cache, so each write goes to the disk.
- **`254:0 rbps=max wbps=2097152 riops=max wiops=max`**: the container's `io.max`, `2mb` as 2097152 bytes per second for device 254:0, `/dev/vda`.
- **`9.994153 seconds, 2.0MB/s`**: 20 MB at 2 MB/s.

```console runnable
$ docker run --rm --device-write-iops /dev/vda:50 alpine:3.22 sh -c 'cat /sys/fs/cgroup/io.max; dd if=/dev/zero of=/tmp/f bs=4k count=200 oflag=direct'; docker run --rm --device-write-bps /dev/nope:1mb alpine:3.22 true; docker run --rm --device-write-bps /dev/vda:fast alpine:3.22 true
254:0 rbps=max wbps=max riops=max wiops=50
200+0 records in
200+0 records out
819200 bytes (800.0KB) copied, 3.894193 seconds, 205.4KB/s
docker: Error response from daemon: stat /dev/nope: no such file or directory

Run 'docker run --help' for more information
invalid argument "/dev/vda:fast" for "--device-write-bps" flag: invalid rate for device: /dev/vda:fast. The correct format is <device-path>:<number>[<unit>]. Number must be a positive integer. Unit is optional and can be kb, mb, or gb

Usage:  docker run [OPTIONS] IMAGE [COMMAND] [ARG...]

Run 'docker run --help' for more information
```

- **`wiops=50`**: 200 writes of 4 KiB took **`3.894193 seconds`**, about 50 per second.
- **`stat /dev/nope`** from the daemon, and **`invalid rate for device`** from the CLI, with the format it wants.

The read twin throttles the same way, on `riops`. The file is written first and `sync`ed, then read
back with `iflag=direct` so the reads really reach the disk:

```console runnable
$ docker run --rm alpine:3.22 sh -c 'dd if=/dev/zero of=/tmp/f bs=1M count=20 oflag=direct 2>/dev/null; sync; dd if=/tmp/f of=/dev/null bs=4k count=200 iflag=direct'
200+0 records in
200+0 records out
819200 bytes (800.0KB) copied, 0.006697 seconds, 116.7MB/s
$ docker run --rm --device-read-iops /dev/vda:50 alpine:3.22 sh -c 'cat /sys/fs/cgroup/io.max; dd if=/dev/zero of=/tmp/f bs=1M count=20 oflag=direct 2>/dev/null; sync; dd if=/tmp/f of=/dev/null bs=4k count=200 iflag=direct'
254:0 rbps=max wbps=max riops=50 wiops=max
200+0 records in
200+0 records out
819200 bytes (800.0KB) copied, 3.845632 seconds, 208.0KB/s
```

`riops=50` in the same `io.max` line, and 200 reads of 4 KiB take **3.845632 seconds** instead of
0.006697 - from 116.7MB/s to 208.0KB/s. Each field of `io.max` is set on its own, so a device can
have a byte limit, an operation limit, both, or neither.

`--blkio-weight` shares the disk by weight instead, but only where the kernel provides `io.weight`;
*Resource limits* showed it failing on this node. Its per-device form, `--blkio-weight-device`,
fails *differently*, and the difference matters more than either flag:

```console runnable
$ docker run --rm --blkio-weight 500 alpine:3.22 true; echo "exit=$?"
docker: Error response from daemon: failed to create task for container: failed to create shim task: OCI runtime create failed: runc create failed: unable to start container process: error during container init: error setting cgroup config for procHooks process: openat2 /sys/fs/cgroup/docker/<id>/io.weight: no such file or directory
exit=127
$ docker run --rm --blkio-weight-device /dev/vda:500 alpine:3.22 sh -c 'echo "io.max: [$(cat /sys/fs/cgroup/io.max 2>&1)]"; echo "io.weight: [$(cat /sys/fs/cgroup/io.weight 2>&1)]"'; echo "exit=$?"
io.max: []
io.weight: [cat: can't open '/sys/fs/cgroup/io.weight': No such file or directory]
exit=0
```

The global weight refuses to start the container, exit **127**. The per-device weight starts it,
exit **0**, and writes nothing at all: `io.max` is empty and there is no `io.weight` to write. A
limit you asked for, did not get, and were not told about - harder to find than the one that fails
loudly. The CLI still checks the value's shape before the daemon sees it:

```console runnable
$ docker run --rm --blkio-weight-device /dev/vda:9999 alpine:3.22 true
invalid argument "/dev/vda:9999" for "--blkio-weight-device" flag: invalid weight for device: /dev/vda:9999
$ docker run --rm --blkio-weight-device /dev/nope:500 alpine:3.22 true
docker: Error response from daemon: stat /dev/nope: no such file or directory
```

The range check is the CLI's, the missing device is the daemon's - the same split as
`--device-write-bps` above.

## What docker update changes

```console runnable
$ docker update --help | sed -n '/Options:/,$p'
Options:
      --blkio-weight uint16        Block IO (relative weight), between 10
                                   and 1000, or 0 to disable (default 0)
      --cpu-period int             Limit CPU CFS (Completely Fair
                                   Scheduler) period
      --cpu-quota int              Limit CPU CFS (Completely Fair
                                   Scheduler) quota
      --cpu-rt-period int          Limit the CPU real-time period in
                                   microseconds
      --cpu-rt-runtime int         Limit the CPU real-time runtime in
                                   microseconds
  -c, --cpu-shares int             CPU shares (relative weight)
      --cpus decimal               Number of CPUs
      --cpuset-cpus string         CPUs in which to allow execution (0-3, 0,1)
      --cpuset-mems string         MEMs in which to allow execution (0-3, 0,1)
  -m, --memory bytes               Memory limit
      --memory-reservation bytes   Memory soft limit
      --memory-swap bytes          Swap limit equal to memory plus swap:
                                   -1 to enable unlimited swap
      --pids-limit int             Tune container pids limit (set -1 for
                                   unlimited)
      --restart string             Restart policy to apply when a
                                   container exits
```

`docker update` changes CPU, memory and process limits, the block I/O weight, and the restart policy of a running container, with no restart:

```console runnable
$ docker run -d --name app alpine:3.22 sleep 1d > /dev/null; docker update --pids-limit 50 --cpus 0.5 app; docker inspect -f '{{.HostConfig.PidsLimit}} {{.HostConfig.NanoCpus}}' app; docker update --ulimit nofile=10 app; docker update --device /dev/fuse app
app
50 500000000
unknown flag: --ulimit

Usage:  docker update [OPTIONS] CONTAINER [CONTAINER...]

Run 'docker update --help' for more information
unknown flag: --device

Usage:  docker update [OPTIONS] CONTAINER [CONTAINER...]

Run 'docker update --help' for more information
```

- **`50 500000000`**: the new pids limit, and half a CPU in billionths.
- **`unknown flag: --ulimit`**, **`unknown flag: --device`**: everything else in this lesson is fixed when the container is created: devices, device rules, GPUs, CDI devices, ulimits and I/O throttles. Changing them means removing the container and running a new one, which is why their values belong in a Compose file rather than in someone's shell history.

```quiz
id: update-scope
question: "A running database needs a higher `nofile` limit and a higher `--pids-limit`. What do you do?"
options:
  - text: "Recreate it with both: ulimits cannot be changed on a running container"
    correct: true
  - text: "`docker update --ulimit nofile=… --pids-limit …`"
    why: "docker update has no --ulimit flag."
  - text: "`docker update --pids-limit …`, then `ulimit -n` inside the container"
    why: "Inside the container, the soft limit can only rise to the hard one."
  - text: "Change default-ulimits and reload the daemon"
    why: "A reload does not apply default-ulimits; a restart does, to containers as they start."
explain: "The pids limit alone could be updated; once the container is recreated anyway, set both."
```

```mistakes Common mistakes
- **Bind-mounting a device.** The node appears and the cgroup refuses it; use `--device`.
- **Creating the node with `mknod`.** It works, and opening it is refused the same way.
- **`--privileged` for one device.** It hands over every device, including the node's disk; name the one device and add only the capability it needs.
- **Expecting `docker exec` to see a CDI device's environment.** It goes to the main process only; read `/proc/1/environ`.
- **`--ulimit nproc` as a per-container limit.** It counts the user ID everywhere; use `--pids-limit`.
- **Reloading the daemon after changing default-ulimits.** They apply after a restart, to containers as they start.
- **Expecting `docker update` to change ulimits or devices.** Recreate the container.
```

## Practice

```task
id: fuse-device
title: /dev/fuse and nothing else
goal: |
  Run **fuser** from `alpine:3.22`, detached, running `sleep 1d`, able to open the host's `/dev/fuse` at the same path for reading and writing. It must not be privileged, and must not be able to create device nodes of that device.
hints:
  - "`--device HOST:CONTAINER:PERMISSIONS`, with `rw`."
setup: docker rm -f fuser >/dev/null 2>&1; true
checks:
  - name: fuser has /dev/fuse, rw, and is not privileged
    run: docker inspect -f '{{json .HostConfig.Devices}} {{.HostConfig.Privileged}}' fuser
    expect: '[{"PathOnHost":"/dev/fuse","PathInContainer":"/dev/fuse","CgroupPermissions":"rw"}] false'
  - name: fuser opens /dev/fuse
    run: docker exec fuser sh -c 'exec 3<>/dev/fuse && echo opened'
    expect: opened
solution: docker run -d --name fuser --device /dev/fuse:/dev/fuse:rw alpine:3.22 sleep 1d
```

```task
id: slow-disk
title: Throttle the writes
goal: "Run **slowdisk** from `alpine:3.22`, detached, running `sleep 1d`, so that it can write at most **1 MB per second** to the node's disk `/dev/vda`."
hints:
  - "`--device-write-bps DEVICE:RATE`, with a unit such as `mb`."
checks:
  - name: slowdisk has a 1 MiB/s write limit on /dev/vda
    run: docker inspect -f '{{json .HostConfig.BlkioDeviceWriteBps}}' slowdisk
    expect: '[{"Path":"/dev/vda","Rate":1048576}]'
  - name: The limit is in its cgroup's io.max
    run: docker exec slowdisk grep -o 'wbps=[0-9]*' /sys/fs/cgroup/io.max
    expect: wbps=1048576
solution: docker run -d --name slowdisk --device-write-bps /dev/vda:1mb alpine:3.22 sleep 1d
```

```exercise
id: cdi-spec
title: A CDI spec of your own
prompt: |
  Write `/etc/cdi/lab.yaml`, a CDI spec of the kind **lab.example/fuse** with one device, **fuse**, that gives a container `/dev/fuse` and the environment variable `FUSE_DEVICE=/dev/fuse`. The checks run a container with `--device lab.example/fuse=fuse`.
file: /etc/cdi/lab.yaml
lang: yaml
starter: |
  cdiVersion: "0.6.0"
  kind: lab.example/fuse
  devices: []
lint:
  - name: Names the device fuse
    match: 'name:\s*"?fuse"?'
  - name: Adds a device node
    match: deviceNodes
checks:
  - name: The daemon discovers lab.example/fuse=fuse
    run: docker info -f '{{range .DiscoveredDevices}}{{println .ID}}{{end}}' | grep -x lab.example/fuse=fuse
    expect: lab.example/fuse=fuse
    within: 5
  - name: A container gets the device and the variable
    run: docker run --rm --device lab.example/fuse=fuse alpine:3.22 sh -c 'echo $FUSE_DEVICE; exec 3<>/dev/fuse && echo opened'
    expect: |-
      /dev/fuse
      opened
setup: sudo mkdir -p /etc/cdi && docker pull -q alpine:3.22 >/dev/null
solution: |
  cdiVersion: "0.6.0"
  kind: lab.example/fuse
  devices:
    - name: fuse
      containerEdits:
        deviceNodes:
          - path: /dev/fuse
        env:
          - FUSE_DEVICE=/dev/fuse
```

```task
id: db-limits
title: Limits for a database
goal: |
  **db** runs from `alpine:3.22` with `sleep 1d`, and its default limits. It needs **8192** open files, soft and hard, and at most **200** processes. Give it both; it must keep its name, image and command.
hints:
  - "Which of the two can `docker update` change? The other one means a new container."
setup: |
  docker rm -f db >/dev/null 2>&1
  docker run -d --name db alpine:3.22 sleep 1d >/dev/null
checks:
  - name: db allows 8192 open files, soft and hard
    run: docker exec db sh -c 'ulimit -n; ulimit -Hn'
    expect: |-
      8192
      8192
  - name: db allows 200 processes
    run: docker inspect -f '{{.HostConfig.PidsLimit}} {{.Config.Image}} {{join .Config.Cmd " "}}' db
    expect: 200 alpine:3.22 sleep 1d
solution: |
  docker rm -f db
  docker run -d --name db --ulimit nofile=8192 --pids-limit 200 alpine:3.22 sleep 1d
```
