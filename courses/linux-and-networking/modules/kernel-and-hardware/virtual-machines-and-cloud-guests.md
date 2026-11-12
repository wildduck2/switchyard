---
id: virtual-machines-and-cloud-guests
title: "Virtual machines and cloud guests"
summary: "Telling a virtual machine from a Linux container and an application container with systemd-detect-virt, the guest drivers a VM needs, setting up a guest at first boot with cloud-init, the state an image must not share when cloned, and giving a clone a new machine ID and new SSH host keys."
minutes: 40
objectives:
  - Define a virtual machine, a Linux container and an application container, and say what each shares
  - Tell which one you are in, with `systemd-detect-virt`
  - Say what guest drivers are for, and see which are running
  - Set up a guest with cloud-init from user data, and read what it did
  - Name what must differ between clones of one image
  - Give a clone a new machine ID and new SSH host keys, with `systemd-machine-id-setup`, `dbus-uuidgen` and `ssh-keygen -A`
sources:
  - title: "systemd-detect-virt(1)"
    url: https://man7.org/linux/man-pages/man1/systemd-detect-virt.1.html
  - title: "machine-id(5)"
    url: https://man7.org/linux/man-pages/man5/machine-id.5.html
  - title: "systemd-machine-id-setup(1)"
    url: https://man7.org/linux/man-pages/man1/systemd-machine-id-setup.1.html
  - title: "systemd-firstboot(1)"
    url: https://man7.org/linux/man-pages/man1/systemd-firstboot.1.html
  - title: "cloud-init documentation"
    url: https://docs.cloud-init.io/en/latest/
  - title: "Virtio on Linux"
    url: https://docs.kernel.org/driver-api/virtio/virtio.html
resources:
  - title: "cloud-init: the NoCloud datasource"
    url: https://docs.cloud-init.io/en/latest/reference/datasources/nocloud.html
    kind: reference
    note: "How to give a guest its settings with no cloud at all, on a small disk."
  - title: "systemd-id128(1)"
    url: https://man7.org/linux/man-pages/man1/systemd-id128.1.html
    kind: reference
    note: "Reading and making the 128-bit ids that systemd uses."
---

## Three things called "a machine"

This course has run in three kinds of box so far, and they look the same at a prompt. They are not the same:

- A **virtual machine** is a whole pretend computer, made by a hypervisor such as KVM, VMware, Hyper-V or Xen. It has its own firmware, its own kernel, and its own disks. A guest can run a different operating system, and a bug in its kernel stays in it.
- A **Linux container**, such as LXC or `systemd-nspawn`, is a group of processes in namespaces, under the host's kernel. It runs a whole system, with an `init`, services and logins, and it feels like a server. It has no kernel of its own.
- An **application container**, such as Docker or Podman, uses the same kernel features, but normally for one program and what it needs, and the image and its process are the unit you ship.

| | Virtual machine | Linux container | Application container |
| --- | --- | --- | --- |
| Own kernel? | Yes | No | No |
| Runs another OS? | Yes | Other Linuxes only | Other Linuxes only |
| Runs `init` and services? | Yes | Yes | Usually one program |
| Starts in | Tens of seconds | A second or two | Milliseconds |
| Memory overhead | A whole kernel, and more | Small | Very small |
| Can load a module? | Yes | No | No |
| Isolation | Strongest | Depends on setup | Depends on setup |

This course has all three to hand. The node is an application container, the lab machine a Linux container, and `vm` a virtual machine. **`systemd-detect-virt`** tells you where you are. Run it in each:

```console runnable
$ systemd-detect-virt
docker

$ systemd-detect-virt -c
docker

$ lab run 'systemd-detect-virt; systemd-detect-virt -c'
systemd-nspawn
systemd-nspawn

$ vm run 'systemd-detect-virt; systemd-detect-virt -c; systemd-detect-virt -v'
qemu
none
qemu
```

`-c` asks about containers only, and `-v` about virtual machines only. With neither, you get the innermost, and on bare metal, `none`, with exit status 1, so a script can use it in `if`:

```console runnable
$ systemd-detect-virt -q -c && echo "in a container"
in a container
```

They look separately, and a container can itself be on a virtual machine. `systemd-detect-virt -v` in this node sees through the container to whatever Docker runs on, and that depends on your computer: `vm-other` under Docker Desktop, for one. A script that wants to know "am I a VM guest?" has to ask `-c` first.

It is also how a unit is limited to one environment: `ConditionVirtualization=!container` in a unit file means do not start in any container. That is why the kernel-tuning units on your system do nothing in a container.

The kernel shows the same difference. The lab machine is on the kernel that this node is on, and the virtual machine is not:

```console runnable
$ [ "$(uname -r)" = "$(lab run 'uname -r')" ] && echo "the lab machine: the same kernel"
the lab machine: the same kernel

$ [ "$(uname -r)" = "$(vm run 'uname -r')" ] || echo "the virtual machine: its own"
the virtual machine: its own
```

## Guest drivers

An emulated network card is slow, as each packet makes the hypervisor copy registers. So a guest usually talks a language made for virtual machines, **virtio**, or the like for its platform. Those are **guest drivers**:

```console runnable
$ vm run 'lspci | grep -ci virtio; lsmod | grep -E "^virtio|^vmw|^hv_" | cut -d" " -f1; ls /sys/bus/virtio/drivers; ls /sys/bus/virtio/devices | wc -l'
3
virtiofs
vmw_vsock_virtio_transport
vmw_vsock_virtio_transport_common
virtio_balloon
virtio_blk
virtio_console
virtio_iommu
virtio_net
virtio_rproc_serial
virtio_scsi
virtiofs
vmw_vsock_virtio_transport
3
```

Three PCI devices speak virtio here: the disk, the second disk controller and the network card. Yet `lsmod` names none of their drivers, because Ubuntu builds `virtio_blk`, `virtio_net` and `virtio_scsi` into the kernel itself, and `lsmod` lists only modules that were loaded later. The three it does list are for sharing a folder with the host (`virtiofs`) and for talking to it over a socket (`vsock`), and nothing here uses them. `/sys/bus/virtio/drivers` lists every virtio driver the kernel has, built in or loaded, and the last line counts the devices bound to them.

| Platform | Guest drivers and tools |
| --- | --- |
| KVM, QEMU | `virtio_blk`, `virtio_net`, `virtio_balloon`, and the service `qemu-guest-agent` |
| VMware | `vmxnet3`, `vmw_pvscsi`, `vmw_balloon`, and `open-vm-tools` |
| Hyper-V, Azure | `hv_netvsc`, `hv_storvsc`, `hv_balloon`, and `linux-azure` |
| Xen | `xen-netfront`, `xen-blkfront` |
| VirtualBox | `vboxguest`, `vboxsf`, built with `dkms` |

Two kinds of thing are in that table:

- **Paravirtual devices** give speed for disks and networks, as above.
- A **guest agent** is a small service that lets the host ask the guest for things: a clean shutdown, its IP addresses, or a freeze of its filesystems before a snapshot. Without one, a host's "shut down" may only be a hard stop.

A **balloon** driver lets a host reclaim memory from a guest while it runs, by having the driver allocate memory and give it back. It explains why `free` in a guest sometimes shows less than was given. A machine from a cloud also has its own kernel flavour, such as `linux-aws` or `linux-azure`, with those drivers built in.

## cloud-init

A cloud image is one disk, handed to any number of guests. Each needs a name, its user's SSH key, and some settings, and nobody is there to type them. **cloud-init** does that: it is a service that runs at first boot, finds a **data source**, and applies it. In a cloud, the data source is a web service at a fixed address. With no cloud, it is a small disk labelled `cidata`, and that is how this course's machine got its settings:

```console runnable
$ vm run 'ls /etc/cloud; dpkg -l cloud-init | tail -n 1 | cut -c1-40; ls /etc/cloud/cloud.cfg.d | head -n 4; ls /var/lib/cloud/instance 2>/dev/null | head -n 6'
build.info
clean.d
cloud-init.disabled
cloud.cfg
cloud.cfg.d
templates
ii  cloud-init     26.1-0ubuntu3~26.04.1
05_logging.cfg
90_dpkg.cfg
README
boot-finished
cloud-config.txt
datasource
handlers
network-config.json
obj.pkl
```

This machine's first boot was during installation of its add-on, and then cloud-init was turned off, by the file `cloud-init.disabled` in that first list. While that file exists, cloud-init does nothing at boot. So try a real run on a fresh one, using the option for a brand-new image, as a guest with its own small data disk.

Three files make a NoCloud data source:

- `user-data` is what you want: a `#cloud-config` file in YAML.
- `meta-data` holds the instance's id and hostname. A **new id** is how cloud-init knows it has not seen this machine before.
- `network-config`, which is optional.

Here is one, on a small disk, which you build with the tool `cloud-localds`:

```console runnable
$ mkdir -p ~/lab/ci; cd ~/lab/ci; printf '%s\n' '#cloud-config' 'hostname: web1' 'users:' '  - default' '  - name: deploy' '    shell: /bin/bash' '    sudo: "ALL=(ALL) NOPASSWD:ALL"' 'packages: []' 'write_files:' '  - path: /etc/motd' '    content: "managed by cloud-init\n"' 'runcmd:' '  - echo first boot done > /var/tmp/ran.txt' > user-data; cat user-data
#cloud-config
hostname: web1
users:
  - default
  - name: deploy
    shell: /bin/bash
    sudo: "ALL=(ALL) NOPASSWD:ALL"
packages: []
write_files:
  - path: /etc/motd
    content: "managed by cloud-init\n"
runcmd:
  - echo first boot done > /var/tmp/ran.txt

$ printf '%s\n' 'instance-id: web1-001' 'local-hostname: web1' > meta-data

$ cloud-localds seed.img user-data meta-data; ls -l seed.img | cut -d" " -f5
374784

$ vm stop; vm boot --cdrom ~/lab/ci/seed.img

$ vm run 'blkid -L cidata; blkid -s LABEL -o value /dev/sr0'
/dev/sr0
cidata
```

The label `cidata` is what cloud-init looks for. Turn cloud-init back on and clear what it remembers: that is the job of **`cloud-init clean`**, and an image builder runs this as the last step before saving an image. Then a reboot runs it from the start, as if for the first time:

```console runnable
$ vm run 'rm -f /etc/cloud/cloud.cfg.d/99-disable.cfg /etc/cloud/cloud-init.disabled; cloud-init clean --logs; ls /var/lib/cloud/instance 2>&1 | cut -d: -f3-'
 No such file or directory

$ vm reboot; vm run 'cloud-init status --wait > /dev/null; cloud-init status; hostname; id deploy | cut -d" " -f1; cat /etc/motd; cat /var/tmp/ran.txt'
status: done
web1
uid=1001(deploy)
managed by cloud-init
first boot done

$ vm run 'cloud-init query instance_id; cloud-init query ds.meta_data.local_hostname; cloud-id; grep -c "Running module" /var/log/cloud-init.log | awk "\$1 > 0 {print \"log has modules\"}"'
web1-001
web1
nocloud
log has modules
```

- **`cloud-init status`** says if it is done, or waits with `--wait`. A script that needs its result runs that first.
- **`/var/log/cloud-init.log`** and `cloud-init-output.log` hold what it did. The second has your `runcmd`'s output, and it is where to look when something did not happen.
- **`/var/lib/cloud/instance`** is its record of this instance. It is why settings run once: it compares the data source's id to this record. A reboot with the same id runs only the per-boot parts.

## What must differ between clones

An image is a snapshot of a running machine. Whatever the image held gets repeated in each clone, and some of that must be unique:

| What | Where | What goes wrong if it is shared |
| --- | --- | --- |
| **Machine ID** | `/etc/machine-id`, and for D-Bus, `/var/lib/dbus/machine-id` | Logs mix up, DHCP and network names collide, monitoring sees one host |
| **SSH host keys** | `/etc/ssh/ssh_host_*` | Every clone can pretend to be every other, and users trust them all |
| **Hostname** | `/etc/hostname` | Logs and prompts cannot tell them apart |
| **Network identity** | MAC address, static IP, DHCP client ID | Address conflicts |
| **Random seed** | `/var/lib/systemd/random-seed` | Predictable random numbers early in boot |
| **Host ID** | `hostid`, from `/etc/hostid` | Licensing and clustering tools get confused |

Look at the first few on this machine:

```console runnable
$ vm run 'wc -c < /etc/machine-id; readlink /var/lib/dbus/machine-id; systemd-id128 machine-id | cmp -s - /etc/machine-id && echo same; systemd-id128 boot-id | wc -c; hostid; ls /etc/ssh/ssh_host_*_key | wc -l'
33
/etc/machine-id
same
33
000a0f02
3
```

The ID is 32 hex digits and a newline, so `wc -c` counts 33. It is not printed here: anything the machine reports to can know it by that ID, so treat it as you would a serial number. The D-Bus file is a link to the same ID, so one reset covers both. `systemd-id128` reads such IDs, and `systemd-id128 new` makes a fresh one.

`hostid` finds no `/etc/hostid` here, so it makes a number from the machine's IPv4 address instead: `10.0.2.15` is `0a 00 02 0f` in hex, and with its two halves swapped that is `000a0f02`. Every clone that gets the same address prints the same number, so a tool that relies on it needs its own `/etc/hostid` in each clone.

So "cleaning" an image means this: stop, wipe each of those, and let the next boot make new ones. A file that is **empty** (not missing) tells `systemd` that this is the first boot, and it makes a new id then. Here is that by hand, on a running machine, and compare before and after:

```console runnable
$ vm run 'cat /etc/machine-id > /tmp/old-id; sha256sum /etc/ssh/ssh_host_ed25519_key.pub | cut -c1-16 > /tmp/old-key; cat /tmp/old-key | wc -c'
17

$ vm run 'truncate -s 0 /etc/machine-id; rm -f /var/lib/dbus/machine-id; systemd-machine-id-setup; ln -sf /etc/machine-id /var/lib/dbus/machine-id; cmp -s /tmp/old-id /etc/machine-id && echo same || echo new'
Initializing machine ID from random generator.
new

$ vm run 'rm -f /etc/ssh/ssh_host_*; ssh-keygen -A | cut -c1-40; ls /etc/ssh/ssh_host_*_key | wc -l; sha256sum /etc/ssh/ssh_host_ed25519_key.pub | cut -c1-16 | cmp -s - /tmp/old-key && echo same || echo new; systemctl restart ssh'
ssh-keygen: generating new host keys: RS
3
new
```

- **`systemd-machine-id-setup`** writes a new ID if the file is empty, from the virtual machine's UUID if there is one, or else at random. Its older relative is **`dbus-uuidgen --ensure`**, which does the same for D-Bus's file.
- **`ssh-keygen -A`** makes any host key that is missing, with the right names. After a change, clients see a warning, and they should: that warning is the protection doing its job.

`cloud-init` would do these for you with its own `ssh_deletekeys` and machine ID steps, on a new instance-id. Without it, **`systemd-firstboot`** fills in what is missing, such as the locale, the timezone, the hostname and the machine ID. It can do that to a disk image from outside with `--root=`, and that is how you would prepare an image with no boot:

```console runnable
$ vm run 'mkdir -p /tmp/rootfs/etc; systemd-firstboot --root=/tmp/rootfs --hostname=clone7 --timezone=UTC --locale=C.UTF-8 --setup-machine-id; ls /tmp/rootfs/etc; cat /tmp/rootfs/etc/hostname; wc -c < /tmp/rootfs/etc/machine-id'
/tmp/rootfs: /etc/locale.conf written.
/tmp/rootfs: /etc/localtime written
/tmp/rootfs: /etc/hostname written.
/tmp/rootfs: /etc/machine-id written.
hostname
kernel
locale.conf
localtime
machine-id
clone7
33

$ dbus-uuidgen | wc -c
33

$ vm stop; cd; rm -rf ~/lab/ci
```

`systemd-firstboot` says what it wrote, one line for each file. The empty `kernel` folder beside them is made every time, whichever settings it is given. The machine ID and `dbus-uuidgen`'s id are each 32 hex digits and a newline. Those are the same kind of id, and the name "machine-id" comes from D-Bus.

```quiz
id: vm-detect
question: "A script should do something only on a virtual machine, not in a container and not on bare metal. Which test?"
options:
  - "`systemd-detect-virt -c`"
  - text: "`systemd-detect-virt -q -v`"
    correct: true
  - "`uname -r`"
  - "`hostnamectl`"
explain: "-v looks only for a hypervisor, -q prints nothing, and the exit status says yes or no. A container on a VM also says yes to -v, so ask -c first when that matters."
```

```quiz
id: vm-kernel
question: "What can a virtual machine do that a Linux container cannot?"
options:
  - "Run `systemd`"
  - "Have its own users and IP address"
  - text: "Load its own kernel modules, or run a different kernel"
    correct: true
  - "Run a web server"
explain: "A container shares the host's kernel, so a module loaded for it would load for everything, and only the host may do that."
```

```quiz
id: vm-cloud-init
question: "An image was booted once, and then saved as a template. New guests start with their data source, and cloud-init does nothing. Why?"
options:
  - "A template cannot run cloud-init"
  - "The data source needs a new label"
  - text: "It remembers that first boot in `/var/lib/cloud/`, and the image was not cleaned with `cloud-init clean`"
    correct: true
  - "User data has to be on the disk"
explain: "It compares instance ids. A new id reruns per-instance modules, and a clean image has no memory of an old one. Builders run `cloud-init clean` as a last step."
```

```quiz
id: vm-clones
question: "Two clones have the same SSH host keys. What is the actual harm?"
options:
  - "ssh refuses to start"
  - text: "Anyone with one clone's key can impersonate the other, and clients have no way to tell"
    correct: true
  - "Users cannot log in to the second"
  - "Their traffic is sent in the clear"
explain: "Host keys are how a client knows which machine it reached. Sharing them makes every clone interchangeable to an attacker."
```

```quiz
id: vm-empty-id
question: "Why might an image hold an empty `/etc/machine-id`, not a missing one?"
options:
  - "A mistake in the image build"
  - text: "An empty file means this is a first boot, with a new id made and written then, and the file's mount can work read-only"
    correct: true
  - "An empty file keeps the old id"
  - "`dbus` needs an empty file"
explain: "machine-id(5) describes it: empty means make a new one on this boot, and `uninitialized` works likewise. A missing one is simply made."
```

## The commands

| Command | What it does |
| --- | --- |
| `systemd-detect-virt`, `-c`, `-v`, `-q` | Says what kind of box this is |
| `cloud-localds seed.img user-data meta-data` | Makes a NoCloud data disk |
| `cloud-init status --wait` | Waits for first-boot setup, and reports |
| `cloud-init clean --logs` | Forgets, so a next boot runs as new |
| `cloud-init query KEY`, `cloud-id` | Reads what the data source said |
| `cat /etc/machine-id`, `systemd-id128 machine-id` | Reads the machine ID |
| `systemd-machine-id-setup` | Writes a new ID if the file is empty |
| `dbus-uuidgen --ensure` | Does the same for D-Bus's copy |
| `ssh-keygen -A` | Makes host keys that are missing |
| `systemd-firstboot --root=DIR …` | Fills in a system's first settings |
| `hostid`, `arch` | Print the host's id and architecture |

```mistakes
- **Saving an image without cleaning it.** Every clone gets one machine ID and one set of SSH keys, and the mistake shows up only when two of them meet in a log or a network.
- **Deleting `/etc/machine-id` rather than emptying it.** It is usually made anyway, but a read-only root cannot make one. Empty is the documented way.
- **Running a kernel tuning service in a container.** Sysctls for the machine cannot be set there, and it fails. `ConditionVirtualization=!container` is how a unit should say so.
- **Expecting `lsmod` to mean something in a container.** It shows the host's modules. A driver you need goes on the host.
- **`write_files` in `user-data` with no `#cloud-config` as its first line.** That line is what tells cloud-init how to read the file. With anything else on the first line, nothing happens.
- **Assuming a shutdown from the host is clean.** Without a guest agent, or ACPI, the host may only be able to pull the plug.
```

## Practice

```task
id: vm-where
title: Where am I?
goal: |
  Write a script `/home/learner/lab/where.sh`, which prints exactly one word, for wherever it runs:

  - `vm` in a virtual machine
  - `container` in a container
  - `metal` otherwise

  Use `systemd-detect-virt`'s exit status, and not its output. The script must be executable, and needs to work with no arguments.

  Remember that a container can itself be on a virtual machine, and think about which test goes first.
setup: |
  mkdir -p /home/learner/lab
  rm -f /home/learner/lab/where.sh
hints:
  - '`systemd-detect-virt -q -c` succeeds in a container, and so ask that first.'
  - '`systemd-detect-virt -q -v` succeeds when there is a hypervisor anywhere underneath.'
  - '`if … then … elif … else … fi`. The check runs the script here, in the lab machine, and in the virtual machine.'
checks:
  - name: it says container in the node
    run: |
      /home/learner/lab/where.sh
    expect: container
  - name: it says container in the lab machine
    run: |
      lab run '/home/learner/lab/where.sh'
    expect: container
    timeout: 120
  - name: it says vm in the virtual machine
    run: |
      base64 -w 0 /home/learner/lab/where.sh > /tmp/where.b64; vm run "echo $(cat /tmp/where.b64) | base64 -d | sh"
    expect: vm
    timeout: 300
solution: |
  printf '%s\n' '#!/bin/sh' 'if systemd-detect-virt -q -c; then' '  echo container' 'elif systemd-detect-virt -q -v; then' '  echo vm' 'else' '  echo metal' 'fi' > /home/learner/lab/where.sh
  chmod +x /home/learner/lab/where.sh
```

```task
id: vm-seed
title: A guest set up by cloud-init
goal: |
  Make a NoCloud seed, in `/home/learner/lab/seed/`, called `seed.img`, with these settings:

  - instance id `task-001`
  - hostname `task1`
  - a user `ops`, with a `/bin/bash` shell
  - a file `/etc/task.conf` that holds the line `ready`

  Build it with `cloud-localds`. There is nothing else to do: the check boots a machine with it.
setup: |
  vm stop
  mkdir -p /home/learner/lab/seed
  rm -f /home/learner/lab/seed/seed.img
hints:
  - '`user-data` starts `#cloud-config`, and takes `hostname:`, `users:` and `write_files:`.'
  - '`meta-data` takes `instance-id:` and `local-hostname:`.'
  - '`cloud-localds seed.img user-data meta-data`.'
checks:
  - name: the seed is labelled right
    run: |
      blkid -o value -s LABEL /home/learner/lab/seed/seed.img
    expect: cidata
  - name: a guest booted with it has those settings
    run: |
      vm stop; vm boot --cdrom /home/learner/lab/seed/seed.img; vm run 'rm -f /etc/cloud/cloud.cfg.d/99-disable.cfg /etc/cloud/cloud-init.disabled; cloud-init clean --logs'; vm reboot; vm run 'cloud-init status --wait > /dev/null; hostname; cloud-init query instance_id; getent passwd ops | cut -d: -f7; cat /etc/task.conf'
    expect: |
      task1
      task-001
      /bin/bash
      ready
    timeout: 300
solution: |
  cd /home/learner/lab/seed
  printf '%s\n' '#cloud-config' 'hostname: task1' 'users:' '  - default' '  - name: ops' '    shell: /bin/bash' 'write_files:' '  - path: /etc/task.conf' '    content: "ready\n"' > user-data
  printf '%s\n' 'instance-id: task-001' 'local-hostname: task1' > meta-data
  cloud-localds seed.img user-data meta-data
  cd
```

```task
id: vm-unique
title: Make a clone unique
goal: |
  The virtual machine is a clone, and it needs an identity of its own. Do the following in it:

  1. Give it a new machine ID, and keep `/var/lib/dbus/machine-id` the same as `/etc/machine-id`.
  2. Give it new SSH host keys, and restart the SSH service so that it uses them.
  3. Set its hostname to `clone7`.

  The setup saved the old ID in `/root/old-id` and the old key's sum in `/root/old-key`. Those stay as they are.
setup: |
  vm stop
  vm run 'cp /etc/machine-id /root/old-id; sha256sum /etc/ssh/ssh_host_ed25519_key.pub | cut -d" " -f1 > /root/old-key'
hints:
  - 'Empty the ID file with `truncate -s 0`, then run `systemd-machine-id-setup`.'
  - '`rm /etc/ssh/ssh_host_*`, then `ssh-keygen -A`. `vm run` keeps working across this, as it does not check the key.'
  - '`hostnamectl set-hostname clone7`.'
checks:
  - name: the machine ID is new
    run: |
      vm run 'cmp -s /root/old-id /etc/machine-id && echo same || echo new; wc -c < /etc/machine-id; cmp -s /etc/machine-id /var/lib/dbus/machine-id && echo match'
    expect: |
      new
      33
      match
    timeout: 300
  - name: the host keys are new
    run: |
      vm run 'sha256sum /etc/ssh/ssh_host_ed25519_key.pub | cut -d" " -f1 | cmp -s - /root/old-key && echo same || echo new; ls /etc/ssh/ssh_host_*_key | wc -l | awk "\$1 >= 1 {print \"has keys\"}"'
    expect: |
      new
      has keys
  - name: the hostname
    run: |
      vm run 'hostname'
    expect: clone7
solution: |
  vm run 'truncate -s 0 /etc/machine-id; rm -f /var/lib/dbus/machine-id; systemd-machine-id-setup; ln -sf /etc/machine-id /var/lib/dbus/machine-id'
  vm run 'rm -f /etc/ssh/ssh_host_*; ssh-keygen -A; systemctl restart ssh'
  vm run 'hostnamectl set-hostname clone7'
```
